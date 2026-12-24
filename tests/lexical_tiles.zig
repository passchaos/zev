const std = @import("std");
const tiles = @import("tiles");
const guard = @import("bitmap/guard_buffer.zig");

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

fn check(words: []const u16, tokens: []const u32, width: usize) !void {
    var expected: [259]f32 = @splat(7);
    var actual: [261]f32 = @splat(7);
    try std.testing.expectEqual(width, reference(words, tokens, width, expected[0..width]));
    try std.testing.expectEqual(width, tiles.computeValidated(words, tokens, width, actual[1..][0..width]));
    for (expected, actual[1..260]) |a, b| try std.testing.expectEqual(@as(u32, @bitCast(a)), @as(u32, @bitCast(b)));
    try std.testing.expectEqual(@as(f32, 7), actual[0]);
    try std.testing.expectEqual(@as(f32, 7), actual[260]);
}

test "prepared physical tiles preserve finite order and first NaN with unaligned rows" {
    var words: [37 * 259 + 8]u16 = undefined;
    var tokens: [129]u32 = undefined;
    const patterns = [_]u16{ 0x5d80, 0x3f80, 0xdd80, 0, 0x8000, 1, 0x8001, 0x3f81, 0x3f82, 0x7f80, 0xff80, 0x7fc1 };
    for (&tokens, 0..) |*id, i| id.* = @intCast((i * 13 + 7) % 37);
    for (0..8) |offset| for (2..66) |width| {
        const weights = words[offset..][0 .. 37 * width];
        for (weights, 0..) |*word, i| word.* = patterns[i % patterns.len];
        for (2..32) |len| try check(weights, tokens[0..len], width);
        for ([_]usize{ 63, 64, 65, 129 }) |len| try check(weights, tokens[0..len], width);
        for (weights, 0..) |*word, i| word.* = ([_]u16{ 0x5d80, 0x3f80, 0xdd80 })[i / width % 3];
        try check(weights, &.{ 0, 1, 2, 0, 1, 2 }, width);
    };
    for ([_]usize{ 127, 128, 129, 255, 256, 259 }) |width| {
        for (words[0 .. 37 * width], 0..) |*word, i| word.* = patterns[i % patterns.len];
        try check(words[0 .. 37 * width], tokens[0..64], width);
        try check(words[0 .. 37 * width], tokens[0..65], width);
    }
}

test "prepared tiles all BF16 patterns across vector tile and scalar residual" {
    var words: [33]u16 = undefined;
    for (0..65536) |bits| {
        @memset(&words, @as(u16, @intCast(bits)));
        try check(&words, &.{ 0, 0 }, 33);
    }
}

test "prepared tiles and generic fallback at both protected page edges" {
    if (comptime @import("builtin").os.tag != .linux and @import("builtin").os.tag != .macos) return error.SkipZigTest;
    const weights = try guard.Buffer(u16).init(3 * 259);
    defer weights.deinit();
    const ids = try guard.Buffer(u32).init(65);
    defer ids.deinit();
    const output = try guard.Buffer(f32).init(259);
    defer output.deinit();
    inline for (.{ guard.Edge.first, guard.Edge.last }) |edge| {
        const tokens = ids.slice(edge, 65);
        for (tokens, 0..) |*id, i| id.* = @intCast(i % 3);
        for (2..260) |width| {
            const rows = weights.slice(edge, 3 * width);
            for (rows, 0..) |*word, i| word.* = ([_]u16{ 0x5d80, 0x3f80, 0xdd80 })[i / width];
            for ([_]usize{ 2, 64, 65 }) |len| {
                var expected: [259]f32 = undefined;
                _ = reference(rows, tokens[0..len], width, &expected);
                const actual = output.slice(edge, width);
                try std.testing.expectEqual(width, tiles.computeValidated(rows, tokens[0..len], width, actual));
                for (expected[0..width], actual) |a, b| try std.testing.expectEqual(@as(u32, @bitCast(a)), @as(u32, @bitCast(b)));
            }
        }
    }
}
