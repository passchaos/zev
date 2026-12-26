const std = @import("std");
const text = @import("text");
const config = @import("comparison_config");
const shared = @import("lexical_calls.zig");
const verify = @import("lexical_verify.zig");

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
        if (!config.lexical_replay or trace_args.next() != null) return error.InvalidArguments;
        return @import("lexical_trace.zig").run(init, path, rounds, sample_ns);
    };
    const width = try number(&args, 768);
    const token_len = try number(&args, 32);
    const rows = try number(&args, 1024);
    const rounds = try number(&args, 28);
    const target_ns = try number(&args, 200_000);
    const offset = try number(&args, 1);
    if (rounds == 0 or target_ns == 0 or rows == 0 or rows > 1 << 20 or width > 1 << 20 or token_len > 1 << 20 or offset > 31 or width > (1 << 28) / rows) return error.InvalidArguments;
    var output_buffer: [8192]u8 = undefined;
    var output = std.Io.File.Writer.init(.stdout(), io, &output_buffer);
    const writer = &output.interface;
    const cold_start = now(io);
    const baseline = try text.resolve(io, .{ .deny = std.EnumSet(text.Profile).initFull() });
    const first_resolve_ns = now(io) - cold_start;
    const available = try text.resolve(io, .{ .pick = .available });
    const planned = try text.resolve(io, .{});
    shared.zev_fs_prepare();
    const calls = shared.Calls{ .baseline = baseline, .available = available, .planned = planned, .base_entry = baseline.route_0.function(0), .extra_entry = available.route_0.function(0) };
    const verified_inputs = try verify.run(&calls);

    const memory = try init.gpa.alloc(u16, width * rows + offset + 32);
    defer init.gpa.free(memory);
    for (memory, 0..) |*word, i| word.* = 0x3c00 + @as(u16, @intCast(i *% 73 % 1280));
    const tokens = try init.gpa.alloc(u32, token_len);
    defer init.gpa.free(tokens);
    for (tokens, 0..) |*token, i| token.* = @intCast((i * 257 + 11) % rows);
    const actual = try init.gpa.alloc(f32, width + 2);
    defer init.gpa.free(actual);
    @memset(actual, 7);
    const expected_output = try init.gpa.alloc(f32, width);
    defer init.gpa.free(expected_output);
    @memset(expected_output, 7);
    const input = shared.Input{ .words = memory[offset..][0 .. width * rows], .tokens = tokens, .width = width };
    const expected = text.direct.scalar(input.words, tokens, width, expected_output);
    for (shared.modes) |mode| {
        const result = calls.batch(mode, input, actual[1..][0..width], 4);
        if (result != expected * 4) return error.IncorrectComparison;
        try verify.equal(expected_output, actual[1..][0..width], token_len);
    }
    const probe_iterations = @max(1, @min(1000, (1 << 20) / @max(1, width * token_len)));
    var probe_ns: i96 = std.math.maxInt(i96);
    const probes: []const shared.Mode = if (config.lexical_replay) &.{ .plan_available, .native_fixed8, .highway_native, .fearless_dynamic } else &.{.baseline_object};
    for (probes) |mode| {
        const start = now(io);
        std.mem.doNotOptimizeAway(calls.batch(mode, input, actual[1..][0..width], probe_iterations));
        probe_ns = @min(probe_ns, @max(1, now(io) - start));
    }
    const iterations: usize = @intCast(@max(1, @min(1_000_000, @divTrunc(@as(i96, @intCast(target_ns)) * probe_iterations, probe_ns))));
    const report = available.explain(.lexicalMeans, token_len);
    try emit(writer, .{
        .type = "metadata",
        .schema = "zev.comparison/1",
        .kernel = "lexicalMeans",
        .length = width,
        .width = width,
        .tokens = token_len,
        .rows = rows,
        .offset = offset,
        .table_bytes = width * rows * 2,
        .selected_row_bytes_upper_bound = width * @min(rows, token_len) * 2,
        .rounds = rounds,
        .iterations = iterations,
        .target_sample_ns = target_ns,
        .cache = "repeated selected rows, four warmup calls per mode",
        .input_pattern = "finite BF16 affine weights, deterministic repeated token IDs",
        .contract = "ordered f64 accumulation per column, f32 conversion, BF16 nearest even",
        .zig = @import("builtin").zig_version_string,
        .backend = @tagName(@import("builtin").zig_backend),
        .baseline_cpu = config.baseline_cpu,
        .native_cpu = config.native_cpu,
        .native_features = config.native_features,
        .build_id = text.build_id,
        .object_ids = text.object_ids,
        .selected = report.selected,
        .planned_selected = planned.explain(.lexicalMeans, token_len).selected,
        .prefer_from = config.lexical_prefer_from,
        .probe_source = report.probe_source,
        .highway_selected = std.mem.span(shared.zev_hwy_target()),
        .first_resolve_ns = first_resolve_ns,
        .expected = expected,
        .verified_inputs = verified_inputs,
        .bitwise_output_validation = true,
        .modes = shared.modes,
        .order = "rotating, alternating forward/reverse",
    });
    for (0..rounds) |round| {
        for (0..shared.modes.len) |position| {
            const index = (round + if (round % 2 == 0) position else shared.modes.len - 1 - position) % shared.modes.len;
            const mode = shared.modes[index];
            const start = now(io);
            const result = calls.batch(mode, input, actual[1..][0..width], iterations);
            const elapsed = now(io) - start;
            if (result != expected * iterations) return error.IncorrectTimedComparison;
            try verify.equal(expected_output, actual[1..][0..width], token_len);
            if (actual[0] != 7 or actual[width + 1] != 7) return error.OverwrittenSentinel;
            try emit(writer, .{ .type = "sample", .mode = mode, .round = round, .position = position, .ns = elapsed, .iterations = iterations, .result = result, .output_verified = true });
        }
        const start = now(io);
        const fresh = try text.resolve(io, .{ .pick = .available });
        const elapsed = now(io) - start;
        std.mem.doNotOptimizeAway(fresh);
        try emit(writer, .{ .type = "resolve", .round = round, .ns = elapsed });
    }
    try writer.flush();
}
