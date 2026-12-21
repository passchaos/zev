const std = @import("std");
const text = @import("text");
const config = @import("comparison_config");
const shared = @import("calls.zig");
const bank = @import("line_bank.zig");
extern fn zev_native_trace_batch([*]const [*]const u8, [*]const usize, usize, usize) usize;

const Trace = struct {
    lines: []const []const u8,
    pointers: []const [*]const u8,
    lengths: []const usize,

    fn batch(self: Trace, calls: *const shared.Calls, mode: shared.Mode, iterations: usize) usize {
        if (mode == .native_inline) return zev_native_trace_batch(self.pointers.ptr, self.lengths.ptr, self.lines.len, iterations);
        var result: usize = 0;
        switch (mode) {
            inline else => |selected| for (0..iterations) |_| {
                for (self.lines) |line| {
                    std.mem.doNotOptimizeAway(line.ptr);
                    result +%= calls.one(selected, line);
                }
            },
        }
        return result;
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
    const start = now(init.io);
    const baseline = try text.resolve(init.io, .{ .deny = std.EnumSet(text.Profile).initFull() });
    const cold_ns = now(init.io) - start;
    const available = try text.resolve(init.io, .{ .pick = .available });
    const planned = try text.resolve(init.io, .{});
    shared.zev_fs_prepare();
    const calls = shared.Calls{ .baseline = baseline, .available = available, .planned = planned, .base_entry = baseline.route_0.function(0), .extra_entry = available.route_0.function(0) };
    const data = try std.Io.Dir.cwd().readFileAlloc(init.io, path, init.gpa, .limited(64 * 1024 * 1024));
    defer init.gpa.free(data);
    const lines = try bank.parse(init.gpa, data);
    defer init.gpa.free(lines);
    const pointers = try init.gpa.alloc([*]const u8, lines.len);
    defer init.gpa.free(pointers);
    const lengths = try init.gpa.alloc(usize, lines.len);
    defer init.gpa.free(lengths);
    var expected: usize = 0;
    var bytes: usize = 0;
    var routes: struct { base: usize = 0, extra: usize = 0 } = .{};
    const extra_available = available.explain(.countStarts, 0).selected != .base;
    for (lines, 0..) |line, index| {
        pointers[index] = line.ptr;
        lengths[index] = line.len;
        bytes += line.len;
        for (line) |byte| expected += @intFromBool(byte & 0xc0 != 0x80);
        const use_extra = extra_available and if (config.prefer_from) |cut| line.len >= cut else false;
        const entry = planned.route_0.function(line.len);
        if (entry != (if (use_extra) calls.extra_entry else calls.base_entry)) return error.IncorrectPlannedRoute;
        if (use_extra) routes.extra += 1 else routes.base += 1;
    }
    const trace = Trace{ .lines = lines, .pointers = pointers, .lengths = lengths };
    for (shared.modes) |mode| {
        if (trace.batch(&calls, mode, 1) != expected) return error.IncorrectTraceComparison;
        const warmed = trace.batch(&calls, mode, 4);
        std.mem.doNotOptimizeAway(warmed);
    }
    const probe_start = now(init.io);
    const checked = trace.batch(&calls, .baseline_object, 1);
    const probe_ns = @max(1, now(init.io) - probe_start);
    std.mem.doNotOptimizeAway(checked);
    const iterations: usize = @intCast(@max(1, @min(100_000, @divTrunc(@as(i96, @intCast(target_ns)), probe_ns))));
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
    const digest_hex = std.fmt.bytesToHex(digest, .lower);
    var buffer: [8192]u8 = undefined;
    var output = std.Io.File.Writer.init(.stdout(), init.io, &buffer);
    const writer = &output.interface;
    try emit(writer, .{
        .type = "metadata",
        .schema = "zev.comparison/1",
        .kernel = "countStarts",
        .length = bytes,
        .offset = 0,
        .workload = "frozen_document_lines",
        .dataset_sha256 = digest_hex[0..],
        .calls_per_iteration = lines.len,
        .rounds = rounds,
        .iterations = iterations,
        .expected = expected,
        .verified_inputs = lines.len,
        .modes = shared.modes,
        .first_resolve_ns = cold_ns,
        .prefer_from = config.prefer_from,
        .planned_routes = routes,
        .selected = available.explain(.countStarts, 0).selected,
        .build_id = text.build_id,
        .object_ids = text.object_ids,
        .baseline_cpu = config.baseline_cpu,
        .native_cpu = config.native_cpu,
        .probe_source = available.explain(.countStarts, 0).probe_source,
        .highway_selected = std.mem.span(shared.zev_hwy_target()),
        .cache = "repeated frozen corpus, four warmup scans",
        .order = "rotating, alternating forward/reverse",
    });
    for (0..rounds) |round| {
        for (0..shared.modes.len) |position| {
            const index = (round + if (round % 2 == 0) position else shared.modes.len - 1 - position) % shared.modes.len;
            const mode = shared.modes[index];
            const sample_start = now(init.io);
            const result = trace.batch(&calls, mode, iterations);
            const elapsed = now(init.io) - sample_start;
            if (result != expected *% iterations) return error.IncorrectTimedTrace;
            try emit(writer, .{ .type = "sample", .mode = mode, .round = round, .position = position, .ns = elapsed, .iterations = iterations, .result = result });
        }
        const resolve_start = now(init.io);
        const fresh = try text.resolve(init.io, .{ .pick = .available });
        const elapsed = now(init.io) - resolve_start;
        std.mem.doNotOptimizeAway(fresh);
        try emit(writer, .{ .type = "resolve", .round = round, .ns = elapsed });
    }
    try writer.flush();
}
