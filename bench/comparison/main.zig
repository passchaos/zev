const std = @import("std");
const text = @import("text");
const config = @import("comparison_config");

extern fn zev_hwy_static([*]const u8, usize) usize;
extern fn zev_hwy_dynamic([*]const u8, usize) usize;
extern fn zev_hwy_native([*]const u8, usize) usize;
extern fn zev_hwy_target() [*:0]const u8;
extern fn zev_fs_prepare() void;
extern fn zev_fs_static([*]const u8, usize) usize;
extern fn zev_fs_dynamic([*]const u8, usize) usize;
extern fn zev_native_batch([*]const u8, usize, usize) usize;

const Mode = enum { scalar_inline, fixed32_inline, baseline_inline, baseline_object, specialized_object, plan_baseline, plan_available, plan_planned, native_inline, highway_static, highway_dynamic, highway_native, fearless_static, fearless_dynamic };
const modes = std.enums.values(Mode);
const Entry = *const fn ([*]const u8, usize) callconv(.c) usize;

const Calls = struct {
    baseline: text.Plan,
    available: text.Plan,
    planned: text.Plan,
    base_entry: Entry,
    extra_entry: Entry,

    fn batch(self: *const Calls, mode: Mode, bytes: []const u8, iterations: usize) usize {
        if (mode == .native_inline) return zev_native_batch(bytes.ptr, bytes.len, iterations);
        var result: usize = 0;
        switch (mode) {
            inline else => |selected| for (0..iterations) |_| {
                // The pointer barrier includes a memory clobber. Inline kernels
                // must read the data on every iteration, just like foreign calls.
                std.mem.doNotOptimizeAway(bytes.ptr);
                result +%= switch (selected) {
                    .scalar_inline => text.direct.scalarCount(bytes),
                    .fixed32_inline => text.direct.fixed32(bytes),
                    .baseline_inline => text.direct.countStarts(bytes),
                    .baseline_object => self.base_entry(bytes.ptr, bytes.len),
                    .specialized_object => self.extra_entry(bytes.ptr, bytes.len),
                    .plan_baseline => self.baseline.countStarts(bytes),
                    .plan_available => self.available.countStarts(bytes),
                    .plan_planned => self.planned.countStarts(bytes),
                    .highway_static => zev_hwy_static(bytes.ptr, bytes.len),
                    .highway_dynamic => zev_hwy_dynamic(bytes.ptr, bytes.len),
                    .highway_native => zev_hwy_native(bytes.ptr, bytes.len),
                    .fearless_static => zev_fs_static(bytes.ptr, bytes.len),
                    .fearless_dynamic => zev_fs_dynamic(bytes.ptr, bytes.len),
                    .native_inline => unreachable,
                };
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

fn verify(calls: *const Calls) !usize {
    var input: [256]u8 = undefined;
    var checked: usize = 0;
    for (0..3) |pattern| {
        for (&input, 0..) |*byte, i| byte.* = switch (pattern) {
            0 => @truncate(i * 73 + 11),
            1 => 0x80,
            else => 0xff,
        };
        for (0..64) |offset| for (0..130) |len| {
            const bytes = input[offset..][0..len];
            var expected: usize = 0;
            for (bytes) |byte| expected += @intFromBool(byte & 0xc0 != 0x80);
            for (modes) |mode| if (calls.batch(mode, bytes, 1) != expected) {
                std.debug.print("comparison mismatch: {s} offset={d} len={d} pattern={d}\n", .{ @tagName(mode), offset, len, pattern });
                return error.IncorrectComparison;
            };
            checked += 1;
        };
    }
    return checked;
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    var args = init.minimal.args.iterate();
    defer args.deinit();
    _ = args.skip();
    const len = if (args.next()) |arg| try std.fmt.parseUnsigned(usize, arg, 10) else 4096;
    const rounds = if (args.next()) |arg| try std.fmt.parseUnsigned(usize, arg, 10) else 28;
    const target_ns = if (args.next()) |arg| try std.fmt.parseUnsigned(usize, arg, 10) else 200_000;
    const offset = if (args.next()) |arg| try std.fmt.parseUnsigned(usize, arg, 10) else 1;
    if (rounds == 0 or target_ns == 0 or offset > 63 or len > 1 << 30) return error.InvalidArguments;
    var output_buffer: [8192]u8 = undefined;
    var output = std.Io.File.Writer.init(.stdout(), io, &output_buffer);
    const writer = &output.interface;

    const cold_start = now(io);
    const baseline = try text.resolve(io, .{ .deny = std.EnumSet(text.Profile).initFull() });
    const first_resolve_ns = now(io) - cold_start;
    const available = try text.resolve(io, .{ .pick = .available });
    const planned = try text.resolve(io, .{});
    zev_fs_prepare();
    // These addresses came from the same real, sealed resolver as the Plan.
    // No synthetic feature set or independently recompiled direct-call body.
    const calls = Calls{ .baseline = baseline, .available = available, .planned = planned, .base_entry = baseline.route_0.function(len), .extra_entry = available.route_0.function(len) };
    const verified_inputs = try verify(&calls);
    const memory = try init.gpa.alloc(u8, len + offset + 64);
    defer init.gpa.free(memory);
    for (memory, 0..) |*byte, i| byte.* = @truncate(i *% 73 +% 11);
    const bytes = memory[offset..][0..len];
    var expected: usize = 0;
    for (bytes) |byte| expected += @intFromBool(byte & 0xc0 != 0x80);
    for (modes) |mode| {
        if (calls.batch(mode, bytes, 1) != expected) return error.IncorrectComparison;
        const warmed = calls.batch(mode, bytes, 4);
        std.mem.doNotOptimizeAway(warmed);
    }
    const probe_iterations = @max(1, @min(1000, (1 << 20) / @max(1, len)));
    const probe_start = now(io);
    const probe_result = calls.batch(.baseline_object, bytes, probe_iterations);
    const probe_ns = @max(1, now(io) - probe_start);
    std.mem.doNotOptimizeAway(probe_result);
    const iterations: usize = @intCast(@max(1, @min(1_000_000, @divTrunc(@as(i96, @intCast(target_ns)) * probe_iterations, probe_ns))));
    const report = available.explain(.countStarts, len);
    try emit(writer, .{
        .type = "metadata",
        .schema = "zev.comparison/1",
        .kernel = "countStarts",
        .length = len,
        .offset = offset,
        .rounds = rounds,
        .iterations = iterations,
        .target_sample_ns = target_ns,
        .cache = "repeated buffer, four warmup calls per mode",
        .input_pattern = "affine raw bytes, not UTF-8 validation",
        .zig = @import("builtin").zig_version_string,
        .backend = @tagName(@import("builtin").zig_backend),
        .baseline_cpu = config.baseline_cpu,
        .native_cpu = config.native_cpu,
        .native_features = config.native_features,
        .build_id = text.build_id,
        .object_ids = text.object_ids,
        .selected = report.selected,
        .planned_selected = planned.explain(.countStarts, len).selected,
        .prefer_from = config.prefer_from,
        .probe_source = report.probe_source,
        .highway_selected = std.mem.span(zev_hwy_target()),
        .first_resolve_ns = first_resolve_ns,
        .expected = expected,
        .verified_inputs = verified_inputs,
        .modes = modes,
        .order = "rotating, alternating forward/reverse",
    });
    for (0..rounds) |round| {
        for (0..modes.len) |position| {
            const index = (round + if (round % 2 == 0) position else modes.len - 1 - position) % modes.len;
            const mode = modes[index];
            const start = now(io);
            const result = calls.batch(mode, bytes, iterations);
            const elapsed = now(io) - start;
            if (result != expected *% iterations) return error.IncorrectTimedComparison;
            try emit(writer, .{ .type = "sample", .mode = mode, .round = round, .position = position, .ns = elapsed, .iterations = iterations, .result = result });
        }
        // Repeated uncached library resolution is measured separately. The
        // first resolve above is the cold library call in this fresh process.
        const start = now(io);
        const fresh = try text.resolve(io, .{ .pick = .available });
        const elapsed = now(io) - start;
        std.mem.doNotOptimizeAway(fresh);
        try emit(writer, .{ .type = "resolve", .round = round, .ns = elapsed });
    }
    try writer.flush();
}
