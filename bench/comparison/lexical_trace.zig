const std = @import("std");
const text = @import("text");
const config = @import("comparison_config");
const calls_mod = @import("lexical_calls.zig");
const bank = @import("lexical_bank.zig");
const verify = @import("lexical_verify.zig");

extern fn zev_native_means_trace([*]const u16, usize, usize, [*]const bank.Option, usize, usize, bool) usize;

fn now(io: std.Io) i96 {
    return std.Io.Clock.now(.awake, io).nanoseconds;
}

fn emit(writer: *std.Io.Writer, value: anytype) !void {
    try std.json.Stringify.value(value, .{}, writer);
    try writer.writeByte('\n');
}

fn batch(parsed: bank.Bank, calls: *const calls_mod.Calls, mode: calls_mod.Mode, iterations: usize) usize {
    if (mode == .native_inline or mode == .native_fixed8) {
        return zev_native_means_trace(parsed.weights.ptr, parsed.weights.len, parsed.width, parsed.options.ptr, parsed.options.len, iterations, mode == .native_fixed8);
    }
    var result: usize = 0;
    switch (mode) {
        .native_inline, .native_fixed8 => unreachable,
        inline else => |selected| for (0..iterations) |_| {
            for (parsed.options) |option| {
                std.mem.doNotOptimizeAway(parsed.weights.ptr);
                std.mem.doNotOptimizeAway(option.tokens);
                const input: calls_mod.Input = .{ .words = parsed.weights, .tokens = option.tokens[0..option.count], .width = parsed.width };
                result +%= calls.one(selected, input, option.output[0..parsed.width]);
                std.mem.doNotOptimizeAway(option.output);
            }
        },
    }
    return result;
}

fn verifyOutputs(parsed: bank.Bank) !void {
    for (parsed.options) |option| {
        try verify.equal(option.expected[0..parsed.width], option.output[0..parsed.width], option.count);
        if ((option.output - 1)[0] != 7 or option.output[parsed.width] != 7) return error.OverwrittenSentinel;
    }
}

pub fn run(init: std.process.Init, path: []const u8, rounds: usize, target_ns: usize) !void {
    if (rounds == 0 or target_ns == 0 or text.Manifest.mode != .runtime) return error.InvalidLexicalReplay;
    const io = init.io;
    const data = try std.Io.Dir.cwd().readFileAlloc(io, path, init.gpa, .limited(4 << 20));
    defer init.gpa.free(data);
    var parsed = try bank.parse(init.gpa, data);
    defer parsed.deinit();
    const cold = now(io);
    const baseline = try text.resolve(io, .{ .deny = std.EnumSet(text.Profile).initFull() });
    const first_resolve_ns = now(io) - cold;
    const available = try text.resolve(io, .{ .pick = .available });
    const planned = try text.resolve(io, .{});
    const calls: calls_mod.Calls = .{ .baseline = baseline, .available = available, .planned = planned, .base_entry = baseline.route_0.function(0), .extra_entry = available.route_0.function(0) };
    calls_mod.zev_fs_prepare();
    const selected = available.explain(.lexicalMeans, 0).selected;
    if (selected == .base or calls.base_entry == calls.extra_entry) return error.NoAdmittedLexicalObject;
    var routes: struct { base: usize = 0, extra: usize = 0 } = .{};
    var token_count: usize = 0;
    for (parsed.options) |option| {
        token_count += option.count;
        const use_extra = if (config.lexical_prefer_from) |cut| option.count >= cut else false;
        const actual = planned.route_0.function(option.count);
        if (actual != if (use_extra) calls.extra_entry else calls.base_entry) return error.WrongLexicalRoute;
        if (use_extra) routes.extra += 1 else routes.base += 1;
    }
    const expected = parsed.options.len * parsed.width;
    for (calls_mod.modes) |mode| {
        if (batch(parsed, &calls, mode, 4) != expected * 4) return error.IncorrectLexicalResult;
        try verifyOutputs(parsed);
    }
    var probe_ns: i96 = std.math.maxInt(i96);
    const probe_iterations = 4;
    for ([_]calls_mod.Mode{ .plan_available, .native_fixed8, .highway_native, .fearless_dynamic }) |mode| {
        const start = now(io);
        std.mem.doNotOptimizeAway(batch(parsed, &calls, mode, probe_iterations));
        probe_ns = @min(probe_ns, @max(1, now(io) - start));
    }
    const iterations: usize = @intCast(@max(1, @min(100_000, @divTrunc(@as(i96, @intCast(target_ns)) * probe_iterations, probe_ns))));
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    var out_buffer: [8192]u8 = undefined;
    var out = std.Io.File.Writer.init(.stdout(), io, &out_buffer);
    const writer = &out.interface;
    try emit(writer, .{
        .type = "metadata",
        .schema = "zev.comparison/1",
        .kernel = "lexicalMeans",
        .workload = "frozen_hetu_lexical",
        .dataset_sha256 = hex,
        .width = parsed.width,
        .rows = parsed.vocab,
        .fetched_rows = parsed.rows,
        .tokens = token_count,
        .calls_per_iteration = parsed.options.len,
        .rounds = rounds,
        .iterations = iterations,
        .modes = calls_mod.modes,
        .expected = expected,
        .bitwise_output_validation = true,
        .verified_inputs = parsed.options.len,
        .mode = text.Manifest.mode,
        .build_id = text.build_id,
        .object_ids = text.object_ids,
        .selected = selected,
        .prefer_from = config.lexical_prefer_from,
        .planned_routes = routes,
        .first_resolve_ns = first_resolve_ns,
        .cache = "four warmups, original model row addresses and repeated prepared option spans",
        .highway_selected = std.mem.span(calls_mod.zev_hwy_target()),
    });
    for (0..rounds) |round| {
        for (0..calls_mod.modes.len) |position| {
            const index = (round + if (round % 2 == 0) position else calls_mod.modes.len - 1 - position) % calls_mod.modes.len;
            const mode = calls_mod.modes[index];
            const start = now(io);
            const result = batch(parsed, &calls, mode, iterations);
            const elapsed = now(io) - start;
            if (result != expected * iterations) return error.IncorrectTimedLexicalResult;
            try verifyOutputs(parsed);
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
