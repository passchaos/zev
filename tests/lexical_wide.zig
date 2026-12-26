//! Focused gate for the wide-column ordered BF16 mean kernel: bit exactness
//! against a scalar strict reference (including every BF16 pattern and
//! adversarial BF16 rounding midpoints that exercise the reciprocal guard),
//! the prepared-row boundary, invalid geometry that must leave output
//! untouched, and accesses that abut protected pages.
const std = @import("std");
const wide = @import("wide");
const guard = @import("bitmap/guard_buffer.zig");

/// Strict ordered scalar reference with first-NaN precedence (matching
/// `lexical_scalar.zig` and `lexical_ordered.zig`).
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
    var expected: [261]f32 = @splat(7);
    var actual: [263]f32 = @splat(7);
    const result = reference(words, tokens, width, expected[0..output_len]);
    try std.testing.expectEqual(result, wide.compute(words, tokens, width, actual[1..][0..output_len]));
    for (expected[0..output_len], actual[1..][0..output_len], 0..) |a, b, column| {
        if (@as(u32, @bitCast(a)) == @as(u32, @bitCast(b))) continue;
        std.debug.print("width={d} tokens={d} column={d} expected={x} actual={x}\n", .{ width, tokens.len, column, @as(u32, @bitCast(a)), @as(u32, @bitCast(b)) });
        return error.IncorrectComparison;
    }
    // Sentinel lanes around the written region must stay untouched.
    try std.testing.expectEqual(@as(f32, 7), actual[0]);
    try std.testing.expectEqual(@as(f32, 7), actual[output_len + 1]);
}

const patterns = [_]u16{
    0x0000, 0x8000, 0x0001, 0x8001, 0x007f, 0x0080, 0x3f80, 0xbf80, 0x3f81, 0x3f82, 0x4000,
    0x5d80, 0xdd80, 0x7f80, 0xff80, 0x7f81, 0xffc1, 0x7fc2, 0x3c00, 0xbc00, 0x477f, 0xc77f,
};

test "wide mean is bit exact across widths, token counts and every block path" {
    var words: [67 * 261]u16 = undefined;
    var tokens: [66]u32 = undefined;
    for (&tokens, 0..) |*token, i| token.* = @intCast((i * 13 + 7) % 67);
    const widths = [_]usize{ 32, 33, 39, 40, 47, 63, 64, 65, 96, 97, 128, 130, 160, 224, 256, 259 };
    for (widths) |width| {
        const rows = words[0 .. 67 * width];
        for (0..3) |variant| {
            for (rows, 0..) |*word, i| word.* = switch (variant) {
                0 => patterns[i % patterns.len],
                1 => ([_]u16{ 0x5d80, 0x3f80, 0xdd80 })[i / width % 3],
                else => 0x3c00 + @as(u16, @intCast(i * 73 % 1024)),
            };
            for ([_]usize{ 1, 2, 3, 6, 11, 24, 64, 65, 66 }) |count| try check(rows, tokens[0..count], width, width);
            // Output shorter than width, an empty token list and a broken row
            // count must all be rejected before any write.
            try check(rows, tokens[0..11], width, 0);
            try check(rows[0 .. rows.len - width], tokens[0..11], width, width);
            try check(rows, tokens[0..0], width, width);
        }
    }
    // Remainder columns of every length below one pass.
    for (33..64) |width| {
        const rows = words[0 .. 67 * width];
        for (rows, 0..) |*word, i| word.* = patterns[i % patterns.len];
        try check(rows, tokens[0..7], width, width);
    }
}

test "wide mean reciprocal guard is bit exact on adversarial midpoints and boundaries" {
    const width = 64;
    const max_rows = 66;
    var words: [max_rows * width]u16 = undefined;
    var ids: [max_rows]u32 = undefined;
    for (&ids, 0..) |*id, i| id.* = @intCast(i);

    // Pairs of adjacent BF16 values covering subnormals, normal even/odd ties,
    // negative ties, and the max-finite-to-infinity boundary.
    const pairs = [_][2]u16{
        .{ 0x0000, 0x0001 }, // subnormal 0 <-> 2^-133 (halfway 0x00008000)
        .{ 0x8000, 0x8001 }, // negative subnormal
        .{ 0x0001, 0x0002 }, // odd subnormal tie
        .{ 0x007f, 0x0080 }, // subnormal -> normal boundary
        .{ 0x3f80, 0x3f81 }, // even normal tie (1.0 <-> 1 + 2^-7)
        .{ 0x3f81, 0x3f82 }, // odd normal tie
        .{ 0xbf80, 0xbf81 }, // negative even normal tie
        .{ 0xbf81, 0xbf82 }, // negative odd normal tie
        .{ 0x7f7e, 0x7f7f }, // top finite tie
        .{ 0x7f7f, 0x7f80 }, // max finite -> +inf
        .{ 0xff7e, 0xff7f }, // negative top finite tie
    };

    // Test exact midpoints (k copies of lo, k copies of hi) and 1-step skews
    // across prime and composite counts so 1/count is non-exact in binary64.
    for ([_]usize{ 2, 3, 5, 6, 7, 9, 10, 11, 12, 13, 17, 24, 31, 64, 65 }) |count| {
        for (0..width) |col| {
            const pair = pairs[col % pairs.len];
            // Mix exact half splits, near-half splits, and an occasional NaN column.
            const split = switch (col % 4) {
                0 => count / 2,
                1 => (count + 1) / 2,
                2 => if (count > 2) count / 3 else 1,
                else => count / 2,
            };
            for (0..count) |row| {
                words[row * width + col] = if (col == 37 and row == 0)
                    0x7fc3
                else if (row < split)
                    pair[0]
                else
                    pair[1];
            }
        }
        try check(words[0 .. count * width], ids[0..count], width, width);
    }

    // Also test a 3-row exact tie where `total * (1/3)` differs by 1 f64 ULP
    // from `total / 3`: rows {a, a, b} and {a, b, b} across hundreds of values.
    var triple_words: [3 * width]u16 = undefined;
    var base: u16 = 0;
    while (base < 0x8000) : (base += 19) {
        for (0..width) |col| {
            const v: u16 = base +% @as(u16, @intCast(col));
            triple_words[0 * width + col] = v;
            triple_words[1 * width + col] = v;
            triple_words[2 * width + col] = v +% 1;
        }
        try check(&triple_words, ids[0..3], width, width);
    }

    // Exercise the f64->f32 midpoint guard (`low29 ~= 0x1000_0000`) directly by
    // summing a normal BF16 (1.0), a BF16 half-step (2^-8), and tiny BF16s
    // around 2^-25 across prime counts so the exact quotient straddles
    // `0x3f80_7fff.8` and `0x3f80_8000.8`.
    for ([_]usize{ 3, 5, 7, 11, 13 }) |count| {
        var adj: u16 = 0x3280;
        while (adj < 0x3480) : (adj += 1) {
            for (0..width) |col| {
                const neg: u16 = if (col % 2 == 0) 0 else 0x8000;
                const lead: u16 = (if ((col / 2) % 2 == 0) @as(u16, 0x3f80) else 0x3f81) | neg;
                const delta: u16 = (adj +% @as(u16, @intCast(col & 7))) | neg;
                for (0..count) |row| {
                    words[row * width + col] = switch (row) {
                        0 => lead,
                        1 => (0x3b80 + @as(u16, @intCast((col >> 2) & 3))) | neg,
                        2 => delta,
                        else => lead,
                    };
                }
            }
            try check(words[0 .. count * width], ids[0..count], width, width);
        }
    }
}

test "wide mean rejects every out of range token before any write" {
    const rows = 66;
    const width = 96;
    var words: [rows * width]u16 = @splat(0x3f80);
    var ids: [24]u32 = undefined;
    for (&ids, 0..) |*id, i| id.* = @intCast(i % rows);
    for (0..ids.len) |bad_position| {
        for ([_]u32{ rows, rows + 1, 4096 }) |bad| {
            ids[bad_position] = bad;
            try check(&words, &ids, width, width);
            ids[bad_position] = @intCast(bad_position % rows);
        }
    }
}

test "wide mean keeps every BF16 pattern bit exact over single and many tokens" {
    const width = 200;
    const rows = 24;
    var words: [rows * width]u16 = undefined;
    var ids: [rows]u32 = undefined;
    for (&ids, 0..) |*id, i| id.* = @intCast(i);
    var expected: [width]f32 = undefined;
    var actual: [width + 2]f32 = @splat(7);
    for (0..65536) |bits| {
        @memset(&words, @intCast(bits));
        for ([_]usize{ 1, 3, 11, rows }) |count| {
            try std.testing.expectEqual(@as(usize, width), reference(words[0 .. count * width], ids[0..count], width, &expected));
            try std.testing.expectEqual(@as(usize, width), wide.compute(words[0 .. count * width], ids[0..count], width, actual[1..][0..width]));
            try std.testing.expectEqualSlices(u32, std.mem.bytesAsSlice(u32, std.mem.sliceAsBytes(&expected)), std.mem.bytesAsSlice(u32, std.mem.sliceAsBytes(actual[1..][0..width])));
        }
    }
    try std.testing.expectEqual(@as(f32, 7), actual[0]);
    try std.testing.expectEqual(@as(f32, 7), actual[width + 1]);
}

test "wide mean inputs tokens and outputs abut both protected pages" {
    if (comptime @import("builtin").os.tag != .linux and @import("builtin").os.tag != .macos) return error.SkipZigTest;
    const rows = 6;
    const weights = try guard.Buffer(u16).init(rows * 259);
    defer weights.deinit();
    const ids = try guard.Buffer(u32).init(rows);
    defer ids.deinit();
    const output = try guard.Buffer(f32).init(259);
    defer output.deinit();
    inline for (.{ guard.Edge.first, guard.Edge.last }) |edge| {
        const tokens = ids.slice(edge, rows);
        for (tokens, 0..) |*id, i| id.* = @intCast(i);
        for (32..260) |width| {
            const words = weights.slice(edge, rows * width);
            for (words, 0..) |*word, i| word.* = ([_]u16{ 0x5d80, 0x3f80, 0xdd80 })[if (i % 3 == 2) 2 else i % 3];
            var expected: [259]f32 = undefined;
            const count = reference(words, tokens, width, &expected);
            const actual = output.slice(edge, width);
            try std.testing.expectEqual(count, wide.compute(words, tokens, width, actual));
            for (expected[0..width], actual) |a, b| try std.testing.expectEqual(@as(u32, @bitCast(a)), @as(u32, @bitCast(b)));
            try std.testing.expectEqual(@as(usize, 0), wide.compute(weights.emptyProtected(edge), ids.emptyProtected(edge), width, output.emptyProtected(edge)));
        }
    }
}
