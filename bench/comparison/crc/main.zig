const std = @import("std");
const text = @import("text");
const config = @import("comparison_config");
const shared = @import("calls.zig");
fn now(io: std.Io) i96 {
    return std.Io.Clock.now(.awake, io).nanoseconds;
}
fn emit(writer: *std.Io.Writer, value: anytype) !void {
    try std.json.Stringify.value(value, .{}, writer);
    try writer.writeByte('\n');
}
fn number(args: anytype, default: usize) !usize {
    return if (args.next()) |arg| try std.fmt.parseUnsigned(usize, arg, 10) else default;
}
pub fn main(init: std.process.Init) !void {
    const io = init.io;
    var args = try init.minimal.args.iterateAllocator(init.gpa);
    defer args.deinit();
    _ = args.skip();
    var trace_args = args;
    if (trace_args.next()) |mode| if (std.mem.eql(u8, mode, "trace")) {
        const path = trace_args.next() orelse return error.MissingTrace;
        const rounds = try number(&trace_args, 28);
        const sample_ns = try number(&trace_args, 400_000);
        if (trace_args.next() != null) return error.InvalidArguments;
        return @import("trace.zig").run(init, path, rounds, sample_ns);
    };
    const length = try number(&args, 4096);
    const polynomial = try number(&args, 0);
    const rounds = try number(&args, 22);
    const target_ns = try number(&args, 200_000);
    const offset = try number(&args, 1);
    const previous = try number(&args, 0xdeadbeef);
    const verify_inputs = try number(&args, 1);
    if (length > 1 << 28 or polynomial > 1 or rounds == 0 or target_ns == 0 or offset > 63 or previous > std.math.maxInt(u32) or verify_inputs > 1 or args.next() != null) return error.InvalidArguments;
    const kind: shared.Kind = @enumFromInt(polynomial);
    var output_buffer: [8192]u8 = undefined;
    var output = std.Io.File.Writer.init(.stdout(), io, &output_buffer);
    const writer = &output.interface;
    const cold = now(io);
    const baseline = try text.resolve(io, .{ .deny = std.EnumSet(text.Profile).initFull() });
    const first_resolve_ns = now(io) - cold;
    const available = try text.resolve(io, .{ .pick = .available });
    const planned = try text.resolve(io, .{});
    var calls = shared.Calls{ .baseline = baseline, .available = available, .planned = planned };
    calls.retarget(length);
    const verified_inputs = if (verify_inputs != 0) try @import("verify.zig").run(&calls) else 0;
    const memory = try init.gpa.alloc(u8, length + offset + 64);
    defer init.gpa.free(memory);
    for (memory, 0..) |*byte, i| byte.* = @truncate(i *% 73 +% 11);
    const bytes = memory[offset..][0..length];
    const expected = shared.Calls.scalar(kind, @intCast(previous), bytes);
    for (shared.modes) |mode| if (calls.batch(mode, kind, @intCast(previous), bytes, 4) != @as(usize, expected) * 4) return error.IncorrectComparison;
    const probe_iterations = @max(1, @min(1000, (1 << 20) / @max(1, length)));
    var probe_ns: i96 = std.math.maxInt(i96);
    const probes: []const shared.Mode = if (config.has_vort) &.{ .plan_available, .native_inline, .highway_native, .vort } else &.{.baseline_object};
    for (probes) |mode| {
        const start = now(io);
        std.mem.doNotOptimizeAway(calls.batch(mode, kind, @intCast(previous), bytes, probe_iterations));
        probe_ns = @min(probe_ns, @max(1, now(io) - start));
    }
    const iterations: usize = @intCast(@max(1, @min(1_000_000, @divTrunc(@as(i96, @intCast(target_ns)) * probe_iterations, probe_ns))));
    const selected = if (kind == .ieee) available.explain(.ieee, length).selected else available.explain(.castagnoli, length).selected;
    const probe_source = if (kind == .ieee) available.explain(.ieee, length).probe_source else available.explain(.castagnoli, length).probe_source;
    const planned_selected = if (kind == .ieee) planned.explain(.ieee, length).selected else planned.explain(.castagnoli, length).selected;
    try emit(writer, .{
        .type = "metadata",
        .schema = "zev.comparison/1",
        .kernel = @tagName(kind),
        .polynomial = kind,
        .length = length,
        .offset = offset,
        .previous = previous,
        .rounds = rounds,
        .iterations = iterations,
        .target_sample_ns = target_ns,
        .cache = "repeated input, four warmup calls per mode",
        .input_pattern = "affine raw bytes",
        .contract = "streaming reflected CRC; distinct IEEE and Castagnoli polynomials",
        .zig = @import("builtin").zig_version_string,
        .backend = @tagName(@import("builtin").zig_backend),
        .mode = text.Manifest.mode,
        .mode_reason = text.Manifest.reason,
        .resolve_kind = if (comptime text.Manifest.mode == .runtime) "runtime probe" else "empty direct Plan; no probe",
        .object_origin = if (comptime text.Manifest.mode == .runtime) "same resolved Plan entries" else "separate baseline C wrappers; no extra variant",
        .baseline_cpu = config.baseline_cpu,
        .native_cpu = config.native_cpu,
        .native_features = config.native_features,
        .build_id = text.build_id,
        .object_ids = text.object_ids,
        .selected = selected,
        .planned_selected = planned_selected,
        .prefer_from = config.prefer_from,
        .probe_source = probe_source,
        .highway_selected = std.mem.span(shared.zev_hwy_crc_target()),
        .first_resolve_ns = first_resolve_ns,
        .expected = expected,
        .verified_inputs = verified_inputs,
        .incremental_validation = true,
        .fearless = "not_run: no CRC adapter in this comparison",
        .modes = shared.modes,
        .order = "rotating, alternating forward/reverse",
    });
    for (0..rounds) |round| {
        for (0..shared.modes.len) |position| {
            const index = (round + if (round % 2 == 0) position else shared.modes.len - 1 - position) % shared.modes.len;
            const mode = shared.modes[index];
            const before = now(io);
            const checksum = calls.batch(mode, kind, @intCast(previous), bytes, iterations);
            const elapsed = now(io) - before;
            if (checksum != @as(usize, expected) * iterations) return error.IncorrectTimedComparison;
            try emit(writer, .{ .type = "sample", .mode = mode, .round = round, .position = position, .ns = elapsed, .iterations = iterations, .result = checksum });
        }
        const before = now(io);
        const fresh = try text.resolve(io, .{ .pick = .available });
        const elapsed = now(io) - before;
        std.mem.doNotOptimizeAway(fresh);
        try emit(writer, .{ .type = "resolve", .round = round, .ns = elapsed });
    }
    try writer.flush();
}
