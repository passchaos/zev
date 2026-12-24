const std = @import("std");
const z = @import("../root.zig");

const IntTypes = .{ u8, i8, u16, i16, u32, i32, u64, i64 };

fn scalarMinMax(comptime T: type, src: []const T) ?struct { minimum: T, maximum: T } {
    if (src.len == 0) return null;
    var lo = src[0];
    var hi = lo;
    for (src[1..]) |v| {
        lo = @min(lo, v);
        hi = @max(hi, v);
    }
    return .{ .minimum = lo, .maximum = hi };
}

fn checkSlice(comptime T: type, src: []const T) !void {
    const expected = scalarMinMax(T, src);
    const got = z.minMaxInt(T, src);
    if (expected) |e| {
        try std.testing.expect(got != null);
        try std.testing.expectEqual(e.minimum, got.?.minimum);
        try std.testing.expectEqual(e.maximum, got.?.maximum);
    } else {
        try std.testing.expect(got == null);
    }
}

test "minMaxInt evaluates exact extrema at comptime for all 8 integer types" {
    comptime {
        @setEvalBranchQuota(500_000);
        for (IntTypes) |T| {
            const U = @Int(.unsigned, @bitSizeOf(T));
            const lo = std.math.minInt(T);
            const hi = std.math.maxInt(T);
            const sign_bit: T = @bitCast(@as(U, 1) << (@bitSizeOf(T) - 1));
            const below_sign: T = @bitCast((@as(U, 1) << (@bitSizeOf(T) - 1)) - 1);

            if (z.minMaxInt(T, &.{}) != null) @compileError("expected null for empty slice");

            const singles = if (@typeInfo(T).int.signedness == .signed)
                [_]T{ lo, -1, 0, 1, hi }
            else
                [_]T{ 0, 1, below_sign, sign_bit, hi };
            for (singles) |v| {
                const r = z.minMaxInt(T, &.{v}).?;
                if (r.minimum != v or r.maximum != v) @compileError("singleton mismatch");
            }

            var buf: [35]T = undefined;
            for (&buf, 0..) |*slot, i| {
                slot.* = @bitCast(@as(U, @truncate(@as(u64, i) *% 0x9e37_79b9_7f4a_7c15 ^ 0x55aa_55aa_55aa_55aa)));
            }
            buf[0] = below_sign;
            buf[17] = sign_bit;
            buf[33] = lo;
            buf[34] = hi;
            for ([_]usize{ 1, 2, 3, 4, 7, 8, 15, 16, 17, 32, 34, 35 }) |len| {
                const exp = scalarMinMax(T, buf[0..len]).?;
                const got = z.minMaxInt(T, buf[0..len]).?;
                if (got.minimum != exp.minimum or got.maximum != exp.maximum) {
                    @compileError("comptime minMaxInt mismatch");
                }
            }
        }
    }
}

test "minMaxInt detects minInt, maxInt, 0, -1, and sign-seam spikes at every lane across dispatch boundaries" {
    const boundary_lens = [_]usize{
        1,  2,  3,   4,   5,   7,   8,   9,   15,  16,  17,  23, 24, 25,
        31, 32, 33,  40,  41,  47,  48,  49,  63,  64,  65,  80, 81, 95,
        96, 97, 127, 128, 129, 160, 161, 255, 256, 257, 289,
    };

    inline for (IntTypes) |T| {
        const U = @Int(.unsigned, @bitSizeOf(T));
        const is_signed = @typeInfo(T).int.signedness == .signed;
        const lo = std.math.minInt(T);
        const hi = std.math.maxInt(T);
        const sign_bit: T = @bitCast(@as(U, 1) << (@bitSizeOf(T) - 1));
        const below_sign: T = @bitCast((@as(U, 1) << (@bitSizeOf(T) - 1)) - 1);
        const neutral: T = if (is_signed) 0 else sign_bit;

        var buf: [296]T align(64) = undefined;

        // Constant slices of every extreme value.
        const constants = if (is_signed)
            [_]T{ lo, lo + 1, -1, 0, 1, hi - 1, hi }
        else
            [_]T{ 0, 1, below_sign, sign_bit, hi - 1, hi };
        for (constants) |c| {
            @memset(&buf, c);
            for ([_]usize{ 1, 3, 4, 8, 16, 32, 64, 128, 256, 289 }) |len| {
                const got = z.minMaxInt(T, buf[0..len]).?;
                try std.testing.expectEqual(c, got.minimum);
                try std.testing.expectEqual(c, got.maximum);
            }
        }

        // Single-lane extreme spikes at every position across all dispatch boundaries.
        for (boundary_lens) |len| {
            const src = buf[1..][0..len];
            std.mem.doNotOptimizeAway(src.ptr);

            // minInt spike in neutral background.
            @memset(src, neutral);
            for (0..len) |pos| {
                src[pos] = lo;
                const got = z.minMaxInt(T, src).?;
                try std.testing.expectEqual(lo, got.minimum);
                try std.testing.expectEqual(if (len == 1) lo else neutral, got.maximum);
                src[pos] = neutral;
            }

            // maxInt spike in neutral background.
            @memset(src, neutral);
            for (0..len) |pos| {
                src[pos] = hi;
                const got = z.minMaxInt(T, src).?;
                try std.testing.expectEqual(if (len == 1) hi else neutral, got.minimum);
                try std.testing.expectEqual(hi, got.maximum);
                src[pos] = neutral;
            }

            // 0 vs -1 (signed) or sign_bit vs below_sign (unsigned): stresses sign-biasing seam.
            const seam_lo: T = if (is_signed) -1 else below_sign;
            const seam_hi: T = if (is_signed) 0 else sign_bit;
            @memset(src, seam_hi);
            for (0..len) |pos| {
                src[pos] = seam_lo;
                const got = z.minMaxInt(T, src).?;
                try std.testing.expectEqual(seam_lo, got.minimum);
                try std.testing.expectEqual(if (len == 1) seam_lo else seam_hi, got.maximum);
                src[pos] = seam_hi;
            }
            @memset(src, seam_lo);
            for (0..len) |pos| {
                src[pos] = seam_hi;
                const got = z.minMaxInt(T, src).?;
                try std.testing.expectEqual(if (len == 1) seam_hi else seam_lo, got.minimum);
                try std.testing.expectEqual(seam_hi, got.maximum);
                src[pos] = seam_lo;
            }
        }
    }
}

test "minMaxInt matches scalar oracle across every 32-byte alignment offset and short/medium lengths" {
    const extra_lens = [_]usize{ 160, 161, 255, 256, 257, 320, 321, 511, 512, 513 };

    inline for (IntTypes) |T| {
        const U = @Int(.unsigned, @bitSizeOf(T));
        const lanes_32 = 32 / @sizeOf(T);
        var buf: [513 + lanes_32 + 4]T align(64) = undefined;
        for (&buf, 0..) |*slot, i| {
            const x = @as(u64, i) *% 0x2545_f491_4f6c_dd1d ^ (@as(u64, i) >> 3) *% 0x9e37_79b9_7f4a_7c15;
            slot.* = @bitCast(@as(U, @truncate(x)));
        }
        std.mem.doNotOptimizeAway(&buf);

        for (0..lanes_32) |offset| {
            try std.testing.expect(z.minMaxInt(T, buf[offset..][0..0]) == null);
            for (1..136) |len| {
                try checkSlice(T, buf[offset..][0..len]);
            }
            for (extra_lens) |len| {
                try checkSlice(T, buf[offset..][0..len]);
            }
        }
    }
}

test "minMaxInt matches scalar oracle across L2 prefetch threshold and large tail seams" {
    const allocator = std.testing.allocator;

    inline for (IntTypes) |T| {
        const U = @Int(.unsigned, @bitSizeOf(T));
        const N: usize = 32 / @sizeOf(T);
        const l2_elems: usize = 32768 / @sizeOf(T);
        const max_len: usize = l2_elems + 32 * N + 7;

        const buf = try allocator.alloc(T, max_len + 4);
        defer allocator.free(buf);
        for (buf, 0..) |*slot, i| {
            const x = (@as(u64, i) +% 17) *% 0x9e37_79b9_7f4a_7c15;
            const raw: U = @truncate(x);
            // Keep background away from true minInt/maxInt so planted extrema are unique.
            const v: T = @bitCast(raw);
            slot.* = if (v == std.math.minInt(T)) std.math.minInt(T) + 1 else if (v == std.math.maxInt(T)) std.math.maxInt(T) - 1 else v;
        }

        const lens = [_]usize{
            l2_elems - 1,
            l2_elems,
            l2_elems + 1,
            l2_elems + 8 * N,
            l2_elems + 8 * N + 1,
            l2_elems + 24 * N - 1,
            l2_elems + 24 * N,
            l2_elems + 24 * N + 1,
            l2_elems + 28 * N + 3,
            max_len,
        };

        for ([_]usize{ 0, 1 }) |offset| {
            for (lens) |len| {
                const src = buf[offset..][0..len];
                try checkSlice(T, src);

                // Plant unique minInt / maxInt at critical loop & prefetch-exit seams.
                const positions = [_]usize{
                    0,
                    len / 2,
                    len - 24 * N - 1,
                    len - 24 * N,
                    len - 8 * N,
                    len - 4 * N,
                    len - N,
                    len - 1,
                };
                for (positions) |pos| {
                    const saved = src[pos];
                    src[pos] = std.math.minInt(T);
                    const got_min = z.minMaxInt(T, src).?;
                    try std.testing.expectEqual(std.math.minInt(T), got_min.minimum);
                    src[pos] = std.math.maxInt(T);
                    const got_max = z.minMaxInt(T, src).?;
                    try std.testing.expectEqual(std.math.maxInt(T), got_max.maximum);
                    src[pos] = saved;
                }
            }
        }
    }
}
