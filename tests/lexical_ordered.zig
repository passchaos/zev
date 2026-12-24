const std = @import("std");
const lexical = @import("lexical");
const guard = @import("bitmap/guard_buffer.zig");

// Bare strict IEEE addition leaves selection between two NaN payloads unspecified;
// LLVM's choice differed between x86 baseline and native. This independent test
// reference explicitly preserves the first NaN accumulator, without changing
// finite accumulation or the frozen comparison oracle.
fn reference(weights: []const u16, tokens: []const u32, width: usize, output: []f32) usize {
    @setFloatMode(.strict);
    if (width == 0 or tokens.len == 0 or weights.len % width != 0 or output.len < width) return 0;
    for (tokens) |token| if (token >= weights.len / width) return 0;
    for (0..width) |column| {
        var total: f64 = 0;
        for (tokens) |token| {
            const bits: u32 = @as(u32, weights[@as(usize, token) * width + column]) << 16;
            if (total == total) total += @as(f32, @bitCast(bits));
        }
        const mean: f32 = @floatCast(total / @as(f64, @floatFromInt(tokens.len)));
        const bits: u32 = @bitCast(mean);
        output[column] = @bitCast((bits +% 0x7fff +% ((bits >> 16) & 1)) & 0xffff0000);
    }
    return width;
}

fn check(words: []const u16, tokens: []const u32, width: usize, output_len: usize) !void {
    var expected: [259]f32 = @splat(7);
    var actual: [261]f32 = @splat(7);
    const result = reference(words, tokens, width, expected[0..output_len]);
    try std.testing.expectEqual(result, lexical.lexicalMeans(words, tokens, width, actual[1..][0..output_len]));
    for (expected, actual[1..260], 0..) |a, b, column| std.testing.expectEqual(@as(u32, @bitCast(a)), @as(u32, @bitCast(b))) catch |err| {
        std.debug.print("width={d} tokens={d} column={d}\n", .{ width, tokens.len, column });
        return err;
    };
    try std.testing.expectEqual(@as(f32, 7), actual[0]);
    try std.testing.expectEqual(@as(f32, 7), actual[260]);
}

test "ordered lexical every short width offset token count and cancellation" {
    var words: [37 * 259 + 8]u16 = undefined;
    var tokens: [31]u32 = undefined;
    const patterns = [_]u16{ 0x5d80, 0x3f80, 0xdd80, 0, 0x8000, 1, 0x8001, 0x3f81, 0x3f82, 0x7f80, 0xff80, 0x7fc1 };
    for (0..8) |offset| for (0..66) |width| {
        const weights = words[offset..][0 .. 37 * width];
        for (weights, 0..) |*word, i| word.* = patterns[i % patterns.len];
        for (&tokens, 0..) |*token, i| token.* = @intCast((i * 13 + 7) % 37);
        for (0..32) |len| try check(weights, tokens[0..len], width, width);
        for (weights, 0..) |*word, i| word.* = ([_]u16{ 0x5d80, 0x3f80, 0xdd80 })[if (width == 0) 0 else i / width % 3];
        try check(weights, &.{ 0, 1, 2, 0, 1, 2 }, width, width);
    };
    for ([_]usize{ 127, 128, 129, 255, 256, 259 }) |width| {
        for (words[0 .. 37 * width], 0..) |*word, i| word.* = patterns[i % patterns.len];
        try check(words[0 .. 37 * width], &.{ 0, 1, 2, 0, 1, 2 }, width, width);
    }
}

test "ordered lexical rejects every invalid geometry before any write" {
    try check(&.{ 0x3f80, 0x4000 }, &.{ 0, 1 }, 2, 2);
    try check(&.{ 0x3f80, 0x4000 }, &.{0}, 3, 3);
    try check(&.{ 0x3f80, 0x4000 }, &.{0}, 2, 1);
    try check(&.{ 0x3f80, 0x4000 }, &.{}, 2, 2);
    try check(&.{}, &.{0}, 2, 2);
    try check(&.{}, &.{0}, 0, 0);
    // Out-of-range token at every position in fused single-pass widths 1..32 must leave output untouched.
    var weights: [4 * 32]u16 = @splat(0x3f80);
    for (1..33) |width| {
        const rows = weights[0 .. 4 * width];
        for (0..5) |bad_pos| {
            var ids = [_]u32{ 0, 1, 2, 3, 1 };
            ids[bad_pos] = 4;
            try check(rows, &ids, width, width);
        }
    }
}

test "ordered lexical all 65536 BF16 patterns in scalar tail and full tile" {
    var words: [33]u16 = undefined;
    for (0..65536) |bits| {
        const word: u16 = @intCast(bits);
        // Repeat each pattern in a tile, a vector and the final scalar column.
        @memset(&words, word);
        try check(&words, &.{0}, 33, 33);
        try check(&.{word}, &.{0}, 1, 1);
        try check(&.{word}, &.{ 0, 0, 0 }, 1, 1);
    }
    // Distinct NaN payloads in overlapping short widths must keep first-NaN precedence.
    var nan_rows: [3 * 31]u16 = @splat(0x3f80);
    for (0..31) |c| {
        nan_rows[c] = 0x7fc1;
        nan_rows[31 + c] = 0x7fc2;
        nan_rows[62 + c] = 0x7fc3;
    }
    for (1..32) |width| {
        var r: [3 * 31]u16 = undefined;
        for (0..3) |row| @memcpy(r[row * width ..][0..width], nan_rows[row * 31 ..][0..width]);
        try check(r[0 .. 3 * width], &.{ 0, 1, 2 }, width, width);
        try check(r[0 .. 3 * width], &.{ 1, 2, 0 }, width, width);
        try check(r[0 .. 3 * width], &.{ 2, 0, 1 }, width, width);
    }
}

test "single column unrolled validation and first NaN precedence" {
    const patterns = [_]u16{ 0, 0x8000, 1, 0x8001, 0x3f80, 0xbf80, 0x5d80, 0xdd80, 0x7f80, 0xff80, 0x7f81, 0xff81, 0x7fc1, 0xffc2 };
    for (patterns) |a| for (patterns) |b| {
        try check(&.{ a, b }, &.{ 0, 1 }, 1, 1);
        for (patterns) |c| try check(&.{ a, b, c }, &.{ 0, 1, 2 }, 1, 1);
    };
    for (0..3) |bad| {
        var ids = [_]u32{ 0, 1, 2 };
        ids[bad] = 3;
        try check(&.{ 0x3f80, 0x4000, 0x4040 }, &ids, 1, 1);
        if (bad < 2) try check(&.{ 0x3f80, 0x4000, 0x4040 }, ids[0..2], 1, 1);
    }
    try check(&.{}, &.{0}, 1, 1);
    try check(&.{0x3f80}, &.{0}, 1, 0);
    try check(&.{0x3f80}, &.{}, 1, 1);
}

test "ordered lexical inputs tokens and outputs abut both protected pages" {
    if (comptime @import("builtin").os.tag != .linux and @import("builtin").os.tag != .macos) return error.SkipZigTest;
    const weights = try guard.Buffer(u16).init(3 * 259);
    defer weights.deinit();
    const ids = try guard.Buffer(u32).init(3);
    defer ids.deinit();
    const output = try guard.Buffer(f32).init(259);
    defer output.deinit();
    inline for (.{ guard.Edge.first, guard.Edge.last }) |edge| {
        const tokens = ids.slice(edge, 3);
        @memcpy(tokens, &[_]u32{ 0, 1, 2 });
        for (0..260) |width| {
            const rows = weights.slice(edge, 3 * width);
            for (rows, 0..) |*word, i| word.* = ([_]u16{ 0x5d80, 0x3f80, 0xdd80 })[if (width == 0) 0 else i / width];
            for ([_]usize{ 1, 2, 3 }) |token_count| {
                var expected: [259]f32 = undefined;
                const count = reference(rows, tokens[0..token_count], width, &expected);
                const actual = output.slice(edge, width);
                try std.testing.expectEqual(count, lexical.lexicalMeans(rows, tokens[0..token_count], width, actual));
                for (expected[0..width], actual) |a, b| try std.testing.expectEqual(@as(u32, @bitCast(a)), @as(u32, @bitCast(b)));
                try std.testing.expectEqual(@as(usize, 0), lexical.lexicalMeans(weights.emptyProtected(edge), ids.emptyProtected(edge), width, output.emptyProtected(edge)));
            }
        }
    }
}
