const std = @import("std");
const one = @import("one");
const experiment = @import("experiment");
const corpus = @import("corpus");
const fixture = @import("fixture");
const shared = @import("calls.zig");
const config = @import("comparison_config");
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
    const case_index = try number(&args, 0);
    const rounds = try number(&args, 32);
    const target_ns = try number(&args, 200_000);
    if (case_index >= corpus.cases.len + 2 or rounds == 0 or target_ns == 0) return error.InvalidArguments;
    var synthetic: ?fixture.Fixture = null;
    defer if (synthetic) |input| input.deinit(init.gpa);
    const Input = struct { name: []const u8, weights: []const u8, streams: []const u8, lengths: [4]u32, output_bytes: usize };
    const input: Input = if (case_index < corpus.cases.len) blk: {
        const data = corpus.cases[case_index];
        break :blk .{ .name = data.name, .weights = data.weights, .streams = data.streams, .lengths = data.lengths, .output_bytes = data.output_bytes };
    } else blk: {
        synthetic = try fixture.make(init.gpa, 65536, case_index == corpus.cases.len + 1);
        const data = synthetic.?;
        break :blk .{ .name = if (case_index == corpus.cases.len) "synthetic-skewed" else "synthetic-uniform", .weights = data.weights, .streams = data.streams, .lengths = data.lengths, .output_bytes = data.expected.len };
    };
    const expected = try init.gpa.alloc(u8, input.output_bytes);
    defer init.gpa.free(expected);
    try fixture.oracle(input.weights, input.streams, input.lengths, expected);
    const memory = try init.gpa.alloc(u8, input.output_bytes + 2);
    defer init.gpa.free(memory);
    @memset(memory, 0xcc);
    const output = memory[1..][0..input.output_bytes];
    // Mutable owned buffers also prevent inline kernels from treating embedded
    // corpus data as immutable constants across the timed memory barriers.
    const weights = try init.gpa.dupe(u8, input.weights);
    defer init.gpa.free(weights);
    const streams = try init.gpa.dupe(u8, input.streams);
    defer init.gpa.free(streams);
    const data = shared.Input{ .weights = weights, .streams = streams, .lengths = &input.lengths };
    const cold = now(io);
    const host = experiment.probe(io);
    const baseline = try experiment.resolveWith(host, .{ .deny = std.EnumSet(experiment.Profile).initFull() });
    const first_resolve_ns = now(io) - cold;
    const calls = try shared.Calls.init(host, input.streams.len, baseline);
    for (shared.modes) |mode| {
        if (calls.batch(mode, data, output, 4) != input.output_bytes * 4 or !std.mem.eql(u8, expected, output)) return error.IncorrectHuffmanComparison;
    }
    const probe_iterations: usize = 4;
    const before = now(io);
    const probe = calls.batch(.baseline_object, data, output, probe_iterations);
    const probe_ns = @max(1, now(io) - before);
    std.mem.doNotOptimizeAway(probe);
    const iterations: usize = @intCast(@max(1, @min(100_000, @divTrunc(@as(i96, @intCast(target_ns)) * probe_iterations, probe_ns))));
    var buffer: [8192]u8 = undefined;
    var stdout = std.Io.File.Writer.init(.stdout(), io, &buffer);
    const writer = &stdout.interface;
    const report = calls.available.explain(.huffman, input.streams.len);
    try emit(writer, .{
        .type = "metadata",
        .schema = "zev.comparison/1",
        .kernel = "huffman",
        .case = input.name,
        .case_index = case_index,
        .length = input.streams.len,
        .output_bytes = input.output_bytes,
        .weights_bytes = input.weights.len,
        .rounds = rounds,
        .iterations = iterations,
        .target_sample_ns = target_ns,
        .expected = input.output_bytes,
        .verified_inputs = @as(usize, 1),
        .output_validation = true,
        .single_mode = one.Manifest.mode,
        .single_plan_bytes = @sizeOf(one.Plan),
        .single_object_ids = one.object_ids,
        .single_build_id = one.build_id,
        .single_selected = calls.single.explain(.huffman, input.streams.len).selected,
        .mode = experiment.Manifest.mode,
        .selected = report.selected,
        .planned_selected = calls.planned.explain(.huffman, input.streams.len).selected,
        .probe_source = report.probe_source,
        .build_id = experiment.build_id,
        .object_ids = experiment.object_ids,
        .baseline_cpu = config.baseline_cpu,
        .native_cpu = config.native_cpu,
        .native_features = config.native_features,
        .first_resolve_ns = first_resolve_ns,
        .modes = shared.modes,
        .order = "rotating, alternating forward/reverse",
        .cache = "repeated tree and streams, four warmup calls per mode",
        .scope = "full parse/build/four-stream decode; single-version group retained",
        .zig = @import("builtin").zig_version_string,
        .backend = @tagName(@import("builtin").zig_backend),
    });
    for (0..rounds) |round| {
        for (0..shared.modes.len) |position| {
            const index = (round + if (round % 2 == 0) position else shared.modes.len - 1 - position) % shared.modes.len;
            const mode = shared.modes[index];
            const start = now(io);
            const result = calls.batch(mode, data, output, iterations);
            const elapsed = now(io) - start;
            if (result != input.output_bytes * iterations or !std.mem.eql(u8, expected, output) or memory[0] != 0xcc or memory[output.len + 1] != 0xcc) return error.IncorrectTimedHuffman;
            try emit(writer, .{ .type = "sample", .mode = mode, .round = round, .position = position, .ns = elapsed, .iterations = iterations, .result = result, .output_verified = true });
        }
        const start = now(io);
        const fresh = try experiment.resolve(io, .{ .pick = .available });
        const elapsed = now(io) - start;
        std.mem.doNotOptimizeAway(fresh);
        try emit(writer, .{ .type = "resolve", .round = round, .ns = elapsed });
    }
    try writer.flush();
}
