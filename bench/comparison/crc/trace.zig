const std = @import("std");
const text = @import("text");
const config = @import("comparison_config");
const shared = @import("calls.zig");
const bank = @import("bank.zig");

const Mode = shared.Mode;
const modes = shared.modes;
extern fn zev_native_crc_trace([*]const bank.Group, usize, bank.Kind, usize, bool) usize;
extern fn zev_native_crc_verify([*]const bank.Group, usize, bank.Kind, bool) bool;

const Entries = struct { base: shared.Entry, extra: shared.Entry };

const Trace = struct {
    source: bank.Bank,
    calls: shared.Calls,
    entries: []Entries,

    fn portable(self: Trace, comptime mode: shared.Mode, iterations: usize, comptime verify: bool) !usize {
        var result: usize = 0;
        for (0..iterations) |_| {
            var index: usize = 0;
            for (self.source.groups) |group| {
                var state: u32 = 0;
                for (group.chunks[0..group.count]) |chunk| {
                    std.mem.doNotOptimizeAway(chunk.ptr);
                    state = switch (mode) {
                        .baseline_object => self.entries[index].base(state, chunk.ptr, chunk.len),
                        .specialized_object => self.entries[index].extra(state, chunk.ptr, chunk.len),
                        else => self.calls.one(mode, self.source.kind, state, chunk.ptr[0..chunk.len]),
                    };
                    if (verify and state != chunk.expected) return error.WrongIntermediateCrc;
                    index += 1;
                }
                result +%= state;
            }
        }
        return result;
    }

    fn batch(self: Trace, mode: Mode, iterations: usize, comptime verify: bool) !usize {
        return switch (mode) {
            .native_inline, .vort => blk: {
                const groups = self.source.groups;
                const vort = mode == .vort;
                if (verify and !zev_native_crc_verify(groups.ptr, groups.len, self.source.kind, vort)) return error.WrongNativeCrc;
                break :blk zev_native_crc_trace(groups.ptr, groups.len, self.source.kind, iterations, vort);
            },
            inline else => |selected| self.portable(selected, iterations, verify),
        };
    }
};

fn now(io: std.Io) i96 {
    return std.Io.Clock.now(.awake, io).nanoseconds;
}

fn emit(writer: *std.Io.Writer, value: anytype) !void {
    try std.json.Stringify.value(value, .{}, writer);
    try writer.writeByte('\n');
}

pub fn run(init: std.process.Init, path: []const u8, rounds: usize, target_ns: usize) !void {
    if (rounds == 0 or target_ns == 0) return error.InvalidArguments;
    const io = init.io;
    const data = try std.Io.Dir.cwd().readFileAlloc(io, path, init.gpa, .limited(64 * 1024 * 1024));
    defer init.gpa.free(data);
    var parsed = try bank.parse(init.gpa, data);
    defer parsed.deinit();
    const cold = now(io);
    const baseline = try text.resolve(io, .{ .deny = std.EnumSet(text.Profile).initFull() });
    const first_resolve_ns = now(io) - cold;
    const available = try text.resolve(io, .{ .pick = .available });
    const planned = try text.resolve(io, .{});
    var count: usize = 0;
    var length: usize = 0;
    var expected: usize = 0;
    for (parsed.groups) |group| {
        count += group.count;
        expected += group.expected;
        for (group.chunks[0..group.count]) |chunk| length += chunk.len;
    }
    const entries = try init.gpa.alloc(Entries, count);
    defer init.gpa.free(entries);
    const replay: Trace = .{ .source = parsed, .calls = .{ .baseline = baseline, .available = available, .planned = planned }, .entries = entries };
    const TraceRoutes = struct {
        base: usize = 0,
        x86_vpclmul: usize = 0,
        x86_pclmul: usize = 0,
        x86_sse42: usize = 0,
        arm_pmull: usize = 0,
        arm_crc32: usize = 0,
    };
    var routes: TraceRoutes = .{};
    var index: usize = 0;
    for (parsed.groups) |group| for (group.chunks[0..group.count]) |chunk| {
        var calls = replay.calls;
        calls.retarget(chunk.len);
        const entry = &entries[index];
        entry.* = .{ .base = calls.base_entry[@intFromEnum(parsed.kind)], .extra = calls.extra_entry[@intFromEnum(parsed.kind)] };
        const selected = if (parsed.kind == .ieee) planned.explain(.ieee, chunk.len).selected else planned.explain(.castagnoli, chunk.len).selected;
        if (comptime text.Manifest.mode == .runtime) {
            const actual = if (parsed.kind == .ieee) planned.route_0.function(chunk.len) else planned.route_1.function(chunk.len);
            if (selected == .base and actual != entry.base) return error.BadBaseRoute;
            if (selected != .base and actual != entry.extra) return error.BadSpecializedRoute;
        }
        switch (selected) {
            inline .base, .x86_vpclmul, .x86_pclmul, .x86_sse42, .arm_pmull, .arm_crc32 => |profile| @field(routes, @tagName(profile)) += 1,
            else => return error.UnexpectedCrcRoute,
        }
        index += 1;
    };
    for (modes) |mode| {
        if (try replay.batch(mode, 1, true) != expected) return error.WrongGroupCrc;
        std.mem.doNotOptimizeAway(try replay.batch(mode, 4, false));
    }
    const probe_iterations = 8;
    var probe_ns: i96 = std.math.maxInt(i96);
    for ([_]Mode{ .plan_available, .native_inline, .highway_native }) |mode| {
        const probe = now(io);
        std.mem.doNotOptimizeAway(try replay.batch(mode, probe_iterations, false));
        probe_ns = @min(probe_ns, @max(1, now(io) - probe));
    }
    const iterations: usize = @intCast(@max(1, @min(100_000, @divTrunc(@as(i96, @intCast(target_ns)) * probe_iterations, probe_ns))));
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    var output_buffer: [8192]u8 = undefined;
    var output = std.Io.File.Writer.init(.stdout(), io, &output_buffer);
    const writer = &output.interface;
    try emit(writer, .{
        .type = "metadata",
        .schema = "zev.comparison/1",
        .kernel = @tagName(parsed.kind),
        .workload = "frozen_vort_crc",
        .dataset_sha256 = hex[0..],
        .groups = parsed.groups.len,
        .length = length,
        .calls_per_iteration = count,
        .verified_inputs = count,
        .expected = expected,
        .modes = modes,
        .rounds = rounds,
        .iterations = iterations,
        .prefer_from = config.prefer_from,
        .mode = text.Manifest.mode,
        .build_id = text.build_id,
        .object_ids = text.object_ids,
        .planned_routes = routes,
        .first_resolve_ns = first_resolve_ns,
        .highway_selected = std.mem.span(shared.zev_hwy_crc_target()),
        .incremental_validation = true,
        .cache = "repeated frozen corpus with four warmup scans",
    });
    for (0..rounds) |round| {
        for (0..modes.len) |position| {
            const mode = modes[(round + if (round % 2 == 0) position else modes.len - 1 - position) % modes.len];
            const start = now(io);
            const result = try replay.batch(mode, iterations, false);
            const ns = now(io) - start;
            if (result != expected *% iterations) return error.WrongTimedCrc;
            try emit(writer, .{ .type = "sample", .mode = mode, .round = round, .position = position, .ns = ns, .iterations = iterations, .result = result });
        }
        const start = now(io);
        const fresh = try text.resolve(io, .{ .pick = .available });
        const ns = now(io) - start;
        std.mem.doNotOptimizeAway(fresh);
        try emit(writer, .{ .type = "resolve", .round = round, .ns = ns });
    }
    try writer.flush();
}
