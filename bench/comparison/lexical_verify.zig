const std = @import("std");
const shared = @import("lexical_calls.zig");
const oracle = @import("text").direct;

pub fn equal(expected: []const f32, actual: []const f32, token_len: usize) !void {
    if (expected.len != actual.len) return error.IncorrectOutputLength;
    for (expected, actual, 0..) |a, b, column| {
        if (@as(u32, @bitCast(a)) == @as(u32, @bitCast(b))) continue;
        // IEEE 754 leaves the sign and payload of a NaN produced by arithmetic
        // unspecified, and the independent oracle is free to associate the
        // ordered sum differently from a vectorized lane accumulator. Single-
        // token rows do no arithmetic across rows so they still require exact
        // bit equality; multi-token rows require both sides to be NaN together.
        if (token_len > 1 and std.math.isNan(a) and std.math.isNan(b)) continue;
        std.debug.print("lexical column={d} expected={x} actual={x}\n", .{ column, @as(u32, @bitCast(a)), @as(u32, @bitCast(b)) });
        return error.IncorrectBf16Comparison;
    }
}

fn check(calls: *const shared.Calls, input: shared.Input, output_len: usize) !void {
    var expected: [40]f32 = @splat(7);
    var actual: [42]f32 = undefined;
    const count = oracle.scalar(input.words, input.tokens, input.width, expected[0..output_len]);
    for (shared.modes) |mode| {
        @memset(&actual, 7);
        const result = calls.batch(mode, input, actual[1..][0..output_len], 1);
        if (result != count) return error.IncorrectComparisonReturn;
        equal(&expected, actual[1..41], input.tokens.len) catch |err| {
            std.debug.print("mode={s} width={d} tokens={d}\n", .{ @tagName(mode), input.width, input.tokens.len });
            return err;
        };
        if (actual[0] != 7 or actual[41] != 7) return error.OverwrittenSentinel;
    }
}

pub fn run(calls: *const shared.Calls) !usize {
    var words: [37 * 33 + 8]u16 = undefined;
    var tokens: [31]u32 = undefined;
    var checked: usize = 0;
    // Every tail through width 33, element-aligned offsets, repeated token IDs.
    for (0..4) |pattern| for (0..8) |offset| for (0..34) |width| {
        for (words[offset..][0 .. 37 * width], 0..) |*word, i| word.* = switch (pattern) {
            0 => @as(u16, 0x3d00) + @as(u16, @intCast(i * 73 % 1024)),
            1 => ([_]u16{ 0x5d80, 0x3f80, 0xdd80 })[if (width == 0) 0 else i / width % 3],
            2 => ([_]u16{ 0, 0x8000, 1, 0x8001, 0x3f80, 0x3f81, 0x3f82 })[i % 7],
            else => ([_]u16{ 0x7f80, 0xff80, 0x7fc1, 0x3f80 })[i % 4],
        };
        for (&tokens, 0..) |*token, i| token.* = @intCast(if (pattern == 1) i % 3 else (i * 13 + 7) % 37);
        for ([_]usize{ 0, 1, 3, 7, 17, 31 }) |token_len| {
            try check(calls, .{ .words = words[offset..][0 .. 37 * width], .tokens = tokens[0..token_len], .width = width }, width);
            checked += 1;
        }
    };
    // All invalid geometries must reject before the first output write.
    const small = [_]u16{ 0x3f80, 0x4000, 0x4040, 0x4080 };
    for ([_]shared.Input{
        .{ .words = &small, .tokens = &.{2}, .width = 2 },
        .{ .words = small[0..3], .tokens = &.{0}, .width = 2 },
        .{ .words = &small, .tokens = &.{0}, .width = 2 },
        .{ .words = &.{}, .tokens = &.{0}, .width = 2 },
    }, 0..) |input, index| {
        try check(calls, input, if (index == 2) 1 else 2);
        checked += 1;
    }
    // Every BF16 bit pattern, including both signs and signaling NaN payloads.
    for (0..2048) |block| {
        for (words[0..32], 0..) |*word, lane| word.* = @intCast(block * 32 + lane);
        try check(calls, .{ .words = words[0..32], .tokens = &.{0}, .width = 32 }, 32);
        checked += 1;
    }
    return checked;
}
