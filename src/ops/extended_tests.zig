const std = @import("std");
const z = @import("../root.zig");

test "extended byte lookup zeros every invalid index at every logical width" {
    inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |n| {
        const D = z.Block(u8, .{ .fixed = n });
        var a: [n]u8 = undefined;
        var b: [n]u8 = undefined;
        for (0..n) |i| {
            a[i] = @intCast(i + 1);
            b[i] = @intCast(i + 129);
        }
        for (0..256) |start| {
            var indices: [n]u8 = undefined;
            for (&indices, 0..) |*index, i| index.* = @truncate(start + i);
            std.mem.doNotOptimizeAway(&indices);
            const single: [n]u8 = D.tableLookup(a, indices);
            const double: [n]u8 = D.tableLookup2(a, b, indices);
            for (indices, 0..) |index, i| {
                try std.testing.expectEqual(if (index < n) a[index] else @as(u8, 0), single[i]);
                const expected: u8 = if (index < n) a[index] else if (index < 2 * n) b[index - n] else 0;
                try std.testing.expectEqual(expected, double[i]);
            }
        }
    }
}

test "extended byte lookup evaluates at comptime on hardware targets" {
    inline for (.{ 8, 16, 32, 64 }) |n| {
        const D = z.Block(u8, .{ .fixed = n });
        const single = comptime D.tableLookup(@splat(11), @splat(n - 1));
        const oob = comptime D.tableLookup(@splat(11), @splat(n));
        const double = comptime D.tableLookup2(@splat(13), @splat(17), @splat(n));
        const double_oob = comptime D.tableLookup2(@splat(13), @splat(17), @splat(2 * n));
        try std.testing.expectEqual(@as(u8, 11), single[0]);
        try std.testing.expectEqual(@as(u8, 0), oob[0]);
        try std.testing.expectEqual(@as(u8, 17), double[0]);
        try std.testing.expectEqual(@as(u8, 0), double_oob[0]);
    }
}

test "extended byte lookup matches scalar across random tables and indices" {
    inline for (.{ 8, 16, 32, 64 }) |n| {
        const D = z.Block(u8, .{ .fixed = n });
        var state: u64 = 0xfeed_face_cafe_babe ^ n;
        for (0..64) |_| {
            var a: [n]u8 = undefined;
            var b: [n]u8 = undefined;
            var indices: [n]u8 = undefined;
            for (0..n) |i| {
                state = state *% 6364136223846793005 +% 1442695040888963407;
                a[i] = @truncate(state >> 16);
                state = state *% 6364136223846793005 +% 1442695040888963407;
                b[i] = @truncate(state >> 24);
                state = state *% 6364136223846793005 +% 1442695040888963407;
                indices[i] = @truncate(state >> 32);
            }
            std.mem.doNotOptimizeAway(&a);
            std.mem.doNotOptimizeAway(&b);
            std.mem.doNotOptimizeAway(&indices);
            const single: [n]u8 = D.tableLookup(a, indices);
            const double: [n]u8 = D.tableLookup2(a, b, indices);
            for (indices, 0..) |idx, i| {
                try std.testing.expectEqual(if (idx < n) a[idx] else @as(u8, 0), single[i]);
                const exp2: u8 = if (idx < n) a[idx] else if (idx < 2 * n) b[idx - n] else 0;
                try std.testing.expectEqual(exp2, double[i]);
            }
        }
    }
}

noinline fn checkIntegers(comptime T: type, comptime n: usize) !void {
    const D = z.Block(T, .{ .fixed = n });
    const U = @Int(.unsigned, @bitSizeOf(T));
    const W = @Int(@typeInfo(T).int.signedness, @bitSizeOf(T) * 2);
    const patterns = [_]U{ 0, 1, 2, 3, std.math.maxInt(U), std.math.maxInt(U) - 1, @as(U, 1) << (@bitSizeOf(T) - 1), (@as(U, 1) << (@bitSizeOf(T) - 1)) - 1 };
    var state: u64 = 0x12345678;
    for (0..80) |iteration| {
        var a: [n]T = undefined;
        var b: [n]T = undefined;
        for (0..n) |lane| {
            state = state *% 6364136223846793005 +% 1;
            a[lane] = @bitCast(if (iteration < 64) patterns[(iteration / 8 + lane) % 8] else @as(U, @truncate(state)));
            state = state *% 6364136223846793005 +% 1;
            b[lane] = @bitCast(if (iteration < 64) patterns[(iteration + lane) % 8] else @as(U, @truncate(state)));
        }
        const high: [n]T = D.mulHigh(a, b);
        const floor: [n]T = D.averageFloor(a, b);
        const ceil: [n]T = D.averageCeil(a, b);
        for (0..n) |lane| {
            const product = @as(W, a[lane]) * @as(W, b[lane]);
            const divisor: W = @as(W, 1) << @bitSizeOf(T);
            const sum = @as(i128, a[lane]) + @as(i128, b[lane]);
            const expected_high: T = @intCast(@divFloor(product, divisor));
            const expected_floor: T = @intCast(@divFloor(sum, 2));
            const expected_ceil: T = @intCast(@divFloor(sum + 1, 2));
            if (high[lane] != expected_high or floor[lane] != expected_floor or ceil[lane] != expected_ceil) {
                std.debug.print("integer mismatch type={s} width={d} iteration={d} lane={d} a={d} b={d} high={d}/{d} floor={d}/{d} ceil={d}/{d}\n", .{ @typeName(T), n, iteration, lane, a[lane], b[lane], high[lane], expected_high, floor[lane], expected_floor, ceil[lane], expected_ceil });
            }
            try std.testing.expectEqual(expected_high, high[lane]);
            try std.testing.expectEqual(expected_floor, floor[lane]);
            try std.testing.expectEqual(expected_ceil, ceil[lane]);
        }
    }
}

test "extended high products and averages match wide scalar arithmetic" {
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64 }) |T| {
        inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |n| try checkIntegers(T, n);
    }
}

test "fixed-point i16 Q15 multiplication rounds ties and saturates at every width" {
    const minimum = std.math.minInt(i16);
    const maximum = std.math.maxInt(i16);
    const values = [_]i16{ minimum, minimum + 1, -23170, -16385, -16384, -16383, -3, -2, -1, 0, 1, 2, 3, 16383, 16384, 16385, 23170, maximum - 1, maximum };
    inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |n| {
        const D = z.Block(i16, .{ .fixed = n });
        for (values) |left| {
            for (0..values.len) |start| {
                var right: [n]i16 = undefined;
                for (&right, 0..) |*value, i| value.* = values[(start + i) % values.len];
                const actual: [n]i16 = D.mulQ15RoundSat(D.splat(left), right);
                for (actual, right) |lane, value| {
                    const rounded = @divFloor(@as(i32, left) * value + 16384, 32768);
                    const expected: i16 = @intCast(std.math.clamp(rounded, minimum, maximum));
                    try std.testing.expectEqual(expected, lane);
                }
            }
        }
    }
}

test "fixed-point i16 pair multiply-add preserves pair order and wraps at every even width" {
    const minimum = std.math.minInt(i16);
    const maximum = std.math.maxInt(i16);
    const left = [_]i16{ minimum, minimum, minimum, maximum, 123, -526, 16384, 0, -1, 301, maximum, maximum };
    const right = [_]i16{ minimum, minimum, maximum, minimum, -837, 144, 2462, -30274, 317, 1, maximum, maximum };
    inline for (.{ 2, 4, 8, 16, 32, 64 }) |n| {
        const D = z.Block(i16, .{ .fixed = n });
        for (0..left.len) |start| {
            var a: [n]i16 = undefined;
            var b: [n]i16 = undefined;
            for (&a, &b, 0..) |*ap, *bp, i| {
                ap.* = left[(start + i) % left.len];
                bp.* = right[(start + i) % right.len];
            }
            const actual: [n / 2]i32 = D.mulAddPairs(a, b);
            for (actual, 0..) |lane, i| {
                const sum = @as(i64, a[2 * i]) * b[2 * i] + @as(i64, a[2 * i + 1]) * b[2 * i + 1];
                try std.testing.expectEqual(@as(i32, @truncate(sum)), lane);
            }
        }
    }
}

test "fixed-point i16 operations evaluate at comptime on hardware targets" {
    const D = z.Block(i16, .{ .fixed = 16 });
    const U32 = z.Block(u32, .{ .fixed = 8 });
    const minimum = std.math.minInt(i16);
    const q15: [16]i16 = comptime D.mulQ15RoundSat(D.splat(minimum), D.splat(minimum));
    const sums: [8]i32 = comptime D.mulAddPairs(D.splat(minimum), D.splat(minimum));
    const brev: [8]u32 = comptime U32.bitReverse(U32.splat(0x8000_0001));
    for (q15) |value| try std.testing.expectEqual(@as(i16, std.math.maxInt(i16)), value);
    for (sums) |value| try std.testing.expectEqual(@as(i32, std.math.minInt(i32)), value);
    for (brev) |value| try std.testing.expectEqual(@as(u32, 0x8000_0001), value);
}

test "extended i16 Q15 diagonal antidiagonal and random pairs match wide scalar reference" {
    const D16 = z.Block(i16, .{ .fixed = 16 });
    var base: i32 = -32768;
    while (base <= 32767) : (base += 16) {
        var a: [16]i16 = undefined;
        var anti: [16]i16 = undefined;
        for (0..16) |i| {
            const v: i16 = @intCast(base + @as(i32, @intCast(i)));
            a[i] = v;
            anti[i] = -1 - v;
        }
        std.mem.doNotOptimizeAway(&a);
        std.mem.doNotOptimizeAway(&anti);
        const diag: [16]i16 = D16.mulQ15RoundSat(a, a);
        const ad: [16]i16 = D16.mulQ15RoundSat(a, anti);
        for (0..16) |i| {
            const exp_d: i16 = @intCast(@min((@as(i32, a[i]) * a[i] + 16384) >> 15, 32767));
            const exp_a: i16 = @intCast(@min((@as(i32, a[i]) * anti[i] + 16384) >> 15, 32767));
            try std.testing.expectEqual(exp_d, diag[i]);
            try std.testing.expectEqual(exp_a, ad[i]);
        }
    }
    inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |n| {
        const D = z.Block(i16, .{ .fixed = n });
        var state: u64 = 0x9e37_79b9_7f4a_7c15 ^ n;
        for (0..32) |iter| {
            var a: [n]i16 = undefined;
            var b: [n]i16 = undefined;
            for (0..n) |i| {
                state = state *% 6364136223846793005 +% 1442695040888963407;
                a[i] = if (iter == 0 and i % 3 == 0) -32768 else @bitCast(@as(u16, @truncate(state >> 32)));
                state = state *% 6364136223846793005 +% 1442695040888963407;
                b[i] = if (iter == 0 and i % 3 == 0) -32768 else if (iter == 0 and i % 3 == 1) -32767 else if (iter == 0) 32767 else @bitCast(@as(u16, @truncate(state >> 32)));
            }
            std.mem.doNotOptimizeAway(&a);
            std.mem.doNotOptimizeAway(&b);
            const q15: [n]i16 = D.mulQ15RoundSat(a, b);
            for (0..n) |i| {
                const exp: i16 = @intCast(@min((@as(i32, a[i]) * b[i] + 16384) >> 15, 32767));
                try std.testing.expectEqual(exp, q15[i]);
            }
            if (comptime n >= 2) {
                const pairs: [n / 2]i32 = D.mulAddPairs(a, b);
                for (0..n / 2) |i| {
                    const sum = @as(i64, a[2 * i]) * b[2 * i] + @as(i64, a[2 * i + 1]) * b[2 * i + 1];
                    try std.testing.expectEqual(@as(i32, @truncate(sum)), pairs[i]);
                }
            }
        }
    }
}

test "extended bitReverse matches scalar across all integer types and widths" {
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64 }) |T| {
        const U = @Int(.unsigned, @bitSizeOf(T));
        inline for (.{ 2, 4, 8, 16, 32, 64 }) |n| {
            const D = z.Block(T, .{ .fixed = n });
            var state: u64 = 0xcafe_babe_dead_beef ^ (@bitSizeOf(T) * 100 + n);
            var in: [n]T = undefined;
            for (&in) |*slot| {
                state = state *% 6364136223846793005 +% 1;
                slot.* = @bitCast(@as(U, @truncate(state)));
            }
            std.mem.doNotOptimizeAway(&in);
            const out: [n]T = D.bitReverse(in);
            for (in, out) |x, y| {
                try std.testing.expectEqual(@bitReverse(@as(U, @bitCast(x))), @as(U, @bitCast(y)));
            }
        }
    }
}

test "extended eight-bit averages and products exhaust every operand pair" {
    inline for (.{ u8, i8 }) |T| {
        const D = z.Block(T, .{ .fixed = 16 });
        for (0..256) |left| for (0..16) |batch| {
            var right: [16]T = undefined;
            for (&right, 0..) |*value, lane| value.* = @bitCast(@as(u8, @intCast(batch * 16 + lane)));
            const a: T = @bitCast(@as(u8, @intCast(left)));
            const high: [16]T = D.mulHigh(D.splat(a), right);
            const floor: [16]T = D.averageFloor(D.splat(a), right);
            const ceil: [16]T = D.averageCeil(D.splat(a), right);
            for (right, 0..) |b, lane| {
                try std.testing.expectEqual(@as(T, @intCast(@divFloor(@as(i32, a) * @as(i32, b), 256))), high[lane]);
                try std.testing.expectEqual(@as(T, @intCast(@divFloor(@as(i32, a) + b, 2))), floor[lane]);
                try std.testing.expectEqual(@as(T, @intCast(@divFloor(@as(i32, a) + b + 1, 2))), ceil[lane]);
            }
        };
    }
}

test "extended single-lane unsigned shifts and averages retain the high bit" {
    inline for (.{ u8, u16, u32, u64 }) |T| {
        const D = z.Block(T, .{ .fixed = 1 });
        const maximum = std.math.maxInt(T);
        const shifted: [1]T = D.shiftRight(D.splat(maximum), 1);
        const floor: [1]T = D.averageFloor(D.splat(0), D.splat(maximum));
        const ceil: [1]T = D.averageCeil(D.splat(0), D.splat(maximum));
        try std.testing.expectEqual(maximum / 2, shifted[0]);
        try std.testing.expectEqual(maximum / 2, floor[0]);
        try std.testing.expectEqual(maximum / 2 + 1, ceil[0]);
    }
}

noinline fn checkShifts(comptime T: type, comptime n: usize) !void {
    const D = z.Block(T, .{ .fixed = n });
    const U = @Int(.unsigned, @bitSizeOf(T));
    const patterns = [_]U{ 0, 1, 3, std.math.maxInt(U), std.math.maxInt(U) - 1, @as(U, 1) << (@bitSizeOf(T) - 1), (@as(U, 1) << (@bitSizeOf(T) - 1)) - 1 };
    for (0..patterns.len) |start| {
        var input: [n]T = undefined;
        for (&input, 0..) |*value, lane| value.* = @bitCast(patterns[(start + lane) % patterns.len]);
        for (0..@bitSizeOf(T)) |amount| {
            const count: std.math.Log2Int(T) = @intCast(amount);
            const shifted: [n]T = D.shiftRight(input, count);
            const left: [n]T = D.rotateLeft(input, count);
            const right: [n]T = D.rotateRight(input, count);
            for (input, 0..) |value, lane| {
                const bits: U = @bitCast(value);
                try std.testing.expectEqual(value >> count, shifted[lane]);
                try std.testing.expectEqual(std.math.rotl(U, bits, count), @as(U, @bitCast(left[lane])));
                try std.testing.expectEqual(std.math.rotr(U, bits, count), @as(U, @bitCast(right[lane])));
            }
        }
    }
}

test "extended shifts and rotations match scalar at every count and integer boundary" {
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64 }) |T| {
        inline for (.{ 1, 4, 16 }) |n| try checkShifts(T, n);
    }
}

test "extended ties-even preserves zeros NaN payloads and exact large values" {
    inline for (.{ f32, f64 }) |T| {
        const Bits = @Int(.unsigned, @bitSizeOf(T));
        const sign: Bits = @as(Bits, 1) << (@bitSizeOf(T) - 1);
        const nan: T = @bitCast(@as(Bits, if (T == f32) 0x7fc12345 else 0x7ff8123456789abc));
        const snan: T = @bitCast(@as(Bits, if (T == f32) 0x7f812345 else 0x7ff0123456789abc));
        const tiny: T = @bitCast(@as(Bits, 1));
        const limit: T = if (T == f32) 0x1p23 else 0x1p52;
        const values = [_]T{ -0.0, 0.0, -0.5, 0.5, -1.5, 1.5, -2.5, 2.5, -3.5, 3.5, -0.75, 0.75, -tiny, tiny, nan, snan, std.math.inf(T), -std.math.inf(T), limit, -limit };
        const expected = [_]T{ -0.0, 0.0, -0.0, 0.0, -2, 2, -2, 2, -4, 4, -1, 1, -0.0, 0.0, nan, snan, std.math.inf(T), -std.math.inf(T), limit, -limit };
        inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |n| {
            const D = z.Block(T, .{ .fixed = n });
            for (0..values.len) |start| {
                var input: [n]T = undefined;
                for (&input, 0..) |*value, lane| value.* = values[(start + lane) % values.len];
                const actual: [n]T = D.roundTiesEven(input);
                for (actual, 0..) |value, lane| try std.testing.expectEqual(@as(Bits, @bitCast(expected[(start + lane) % values.len])), @as(Bits, @bitCast(value)));
            }
            // Every halfway case around zero, plus a representable value on
            // either side, is checked against integer parity as the oracle.
            for (0..128) |integer| {
                const lower: T = @floatFromInt(integer);
                const half = lower + 0.5;
                const even: T = @floatFromInt(integer + (integer & 1));
                const result: [n]T = D.roundTiesEven(D.splat(half));
                const below: [n]T = D.roundTiesEven(D.splat(std.math.nextAfter(T, half, 0)));
                const above: [n]T = D.roundTiesEven(D.splat(std.math.nextAfter(T, half, std.math.inf(T))));
                try std.testing.expectEqual(even, result[0]);
                try std.testing.expectEqual(lower, below[0]);
                try std.testing.expectEqual(lower + 1, above[0]);
            }
            const negative_zero: [n]Bits = @bitCast(D.roundTiesEven(D.splat(-0.5)));
            try std.testing.expectEqual(sign, negative_zero[0]);
        }
    }
}

noinline fn checkConversion(comptime F: type, comptime I: type, comptime n: usize) !void {
    const D = z.Block(F, .{ .fixed = n });
    const ID = z.Block(I, .{ .fixed = n });
    const signed = @typeInfo(I).int.signedness == .signed;
    const bound = @as(u128, 1) << (@bitSizeOf(I) - @as(usize, @intFromBool(signed)));
    const upper: F = @floatFromInt(bound);
    const lower: F = @floatFromInt(std.math.minInt(I));
    const inputs = [_]F{ std.math.nan(F), std.math.inf(F), -std.math.inf(F), -0.0, 0.0, -1.75, 1.75, lower, upper, std.math.nextAfter(F, upper, 0), std.math.nextAfter(F, lower, -std.math.inf(F)), std.math.nextAfter(F, lower, std.math.inf(F)) };
    for (0..inputs.len) |start| {
        var input: [n]F = undefined;
        for (&input, 0..) |*value, lane| value.* = inputs[(start + lane) % inputs.len];
        const actual: [n]I = D.floatToIntSat(I, input);
        for (input, 0..) |value, lane| {
            const expected: I = if (std.math.isNan(value)) 0 else if (value >= upper) std.math.maxInt(I) else if (value <= lower) std.math.minInt(I) else @intFromFloat(value);
            try std.testing.expectEqual(expected, actual[lane]);
        }
    }
    const integers = [_]I{ 0, 1, std.math.minInt(I), std.math.maxInt(I) };
    for (integers) |integer| {
        const actual: [n]F = ID.intToFloat(F, ID.splat(integer));
        for (actual) |value| try std.testing.expectEqual(@as(F, @floatFromInt(integer)), value);
    }
}

test "extended saturating conversions cover exact exclusive integer bounds" {
    inline for (.{ f32, f64 }) |F| inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64 }) |I| {
        inline for (.{ 1, 2, 4, 8, 16 }) |n| try checkConversion(F, I, n);
    };
}

test "extended eight-bit 32-lane averages exhaust every operand pair" {
    inline for (.{ u8, i8 }) |T| {
        const D = z.Block(T, .{ .fixed = 32 });
        for (0..256) |left| for (0..8) |batch| {
            var right: [32]T = undefined;
            for (&right, 0..) |*value, lane| value.* = @bitCast(@as(u8, @intCast(batch * 32 + lane)));
            const a: T = @bitCast(@as(u8, @intCast(left)));
            const floor: [32]T = D.averageFloor(D.splat(a), right);
            const ceil: [32]T = D.averageCeil(D.splat(a), right);
            for (right, 0..) |b, lane| {
                try std.testing.expectEqual(@as(T, @intCast(@divFloor(@as(i32, a) + b, 2))), floor[lane]);
                try std.testing.expectEqual(@as(T, @intCast(@divFloor(@as(i32, a) + b + 1, 2))), ceil[lane]);
            }
        };
    }
}

test "extended minNumber and maxNumber preserve signed zeros sNaN and canonical NaN" {
    inline for (.{ f32, f64 }) |T| {
        const Bits = @Int(.unsigned, @bitSizeOf(T));
        const qnan: T = std.math.nan(T);
        const qnan_payload: T = @bitCast(@as(Bits, if (T == f32) 0x7fc12345 else 0x7ff8123456789abc));
        const neg_qnan: T = @bitCast(@as(Bits, if (T == f32) 0xffc12345 else 0xfff8123456789abc));
        const snan: T = @bitCast(@as(Bits, if (T == f32) 0x7f812345 else 0x7ff0123456789abc));
        const neg_snan: T = @bitCast(@as(Bits, if (T == f32) 0xff812345 else 0xfff0123456789abc));
        const values = [_]T{ -std.math.inf(T), -2.5, -0.0, 0.0, 2.5, std.math.inf(T), qnan, qnan_payload, neg_qnan, snan, neg_snan };
        inline for (.{ 1, 2, 4, 8, 16 }) |n| {
            const D = z.Block(T, .{ .fixed = n });
            for (0..values.len) |i| for (0..values.len) |j| {
                var a: [n]T = undefined;
                var b: [n]T = undefined;
                for (&a, &b, 0..) |*ap, *bp, lane| {
                    ap.* = values[(i + lane) % values.len];
                    bp.* = values[(j + lane * 3) % values.len];
                }
                const mn: [n]T = D.minNumber(a, b);
                const mx: [n]T = D.maxNumber(a, b);
                for (a, b, mn, mx) |av, bv, mv, xv| {
                    const a_nan = std.math.isNan(av);
                    const b_nan = std.math.isNan(bv);
                    const ab: Bits = @bitCast(av);
                    const bb: Bits = @bitCast(bv);
                    const exp_min: Bits = if (a_nan and b_nan)
                        @bitCast(qnan)
                    else if (a_nan)
                        bb
                    else if (b_nan)
                        ab
                    else if (av == 0 and bv == 0)
                        ab | bb
                    else if (av < bv)
                        ab
                    else
                        bb;
                    const exp_max: Bits = if (a_nan and b_nan)
                        @bitCast(qnan)
                    else if (a_nan)
                        bb
                    else if (b_nan)
                        ab
                    else if (av == 0 and bv == 0)
                        ab & bb
                    else if (av > bv)
                        ab
                    else
                        bb;
                    try std.testing.expectEqual(exp_min, @as(Bits, @bitCast(mv)));
                    try std.testing.expectEqual(exp_max, @as(Bits, @bitCast(xv)));
                }
            };
        }
    }
}

test "extended numeric and average operations evaluate at comptime on hardware widths" {
    const F32 = z.Block(f32, .{ .fixed = 8 });
    const F64 = z.Block(f64, .{ .fixed = 4 });
    const U8 = z.Block(u8, .{ .fixed = 32 });
    const I8 = z.Block(i8, .{ .fixed = 32 });
    const U16 = z.Block(u16, .{ .fixed = 16 });
    const I16 = z.Block(i16, .{ .fixed = 16 });
    const r32: [8]f32 = comptime F32.roundTiesEven(.{ -2.5, -1.5, -0.5, 0.5, 1.5, 2.5, 3.5, 4.5 });
    const r64: [4]f64 = comptime F64.roundTiesEven(.{ -1.5, -0.5, 0.5, 2.5 });
    const c32: [8]i32 = comptime F32.floatToIntSat(i32, .{ std.math.nan(f32), -std.math.inf(f32), -2.9, -0.0, 0.0, 2.9, 0x1p31, std.math.inf(f32) });
    const mn32: [8]f32 = comptime F32.minNumber(.{ -0.0, 0.0, std.math.nan(f32), 3.0, 1.0, 2.0, -5.0, 4.0 }, .{ 0.0, -0.0, 5.0, std.math.nan(f32), 2.0, 1.0, -1.0, 4.0 });
    const u8c: [32]u8 = comptime U8.averageCeil(U8.splat(254), U8.splat(255));
    const u8f: [32]u8 = comptime U8.averageFloor(U8.splat(254), U8.splat(255));
    const i8c: [32]i8 = comptime I8.averageCeil(I8.splat(-128), I8.splat(-127));
    const i8f: [32]i8 = comptime I8.averageFloor(I8.splat(-128), I8.splat(-127));
    const u16c: [16]u16 = comptime U16.averageCeil(U16.splat(65534), U16.splat(65535));
    const i16f: [16]i16 = comptime I16.averageFloor(I16.splat(-32768), I16.splat(-32767));
    try std.testing.expectEqualSlices(f32, &.{ -2, -2, -0.0, 0.0, 2, 2, 4, 4 }, &r32);
    try std.testing.expectEqualSlices(f64, &.{ -2, -0.0, 0.0, 2 }, &r64);
    try std.testing.expectEqualSlices(i32, &.{ 0, std.math.minInt(i32), -2, 0, 0, 2, std.math.maxInt(i32), std.math.maxInt(i32) }, &c32);
    try std.testing.expectEqual(@as(u32, 0x80000000), @as(u32, @bitCast(mn32[0])));
    try std.testing.expectEqual(@as(u32, 0x80000000), @as(u32, @bitCast(mn32[1])));
    try std.testing.expectEqual(@as(f32, 5.0), mn32[2]);
    try std.testing.expectEqual(@as(f32, 3.0), mn32[3]);
    try std.testing.expectEqual(@as(u8, 255), u8c[0]);
    try std.testing.expectEqual(@as(u8, 254), u8f[0]);
    try std.testing.expectEqual(@as(i8, -127), i8c[0]);
    try std.testing.expectEqual(@as(i8, -128), i8f[0]);
    try std.testing.expectEqual(@as(u16, 65535), u16c[0]);
    try std.testing.expectEqual(@as(i16, -32768), i16f[0]);
    const fl32: [8]f32 = comptime F32.floor(.{ -1.5, -0.5, -0.0, 0.0, 0.5, 1.5, 2.5, -2.5 });
    const ce32: [8]f32 = comptime F32.ceil(.{ -1.5, -0.5, -0.0, 0.0, 0.5, 1.5, 2.5, -2.5 });
    const tr32: [8]f32 = comptime F32.trunc(.{ -1.5, -0.5, -0.0, 0.0, 0.5, 1.5, 2.5, -2.5 });
    const ro32: [8]f32 = comptime F32.round(.{ -1.5, -0.5, -0.0, 0.0, 0.5, 1.5, 2.5, -2.5 });
    try std.testing.expectEqualSlices(f32, &.{ -2, -1, -0.0, 0.0, 0, 1, 2, -3 }, &fl32);
    try std.testing.expectEqualSlices(f32, &.{ -1, -0.0, -0.0, 0.0, 1, 2, 3, -2 }, &ce32);
    try std.testing.expectEqualSlices(f32, &.{ -1, -0.0, -0.0, 0.0, 0, 1, 2, -2 }, &tr32);
    try std.testing.expectEqualSlices(f32, &.{ -2, -1, -0.0, 0.0, 1, 2, 3, -3 }, &ro32);
}

test "extended floor ceil trunc and round preserve signed zeros NaNs and exact boundaries" {
    inline for (.{ f32, f64 }) |T| {
        const Bits = @Int(.unsigned, @bitSizeOf(T));
        const sign: Bits = @as(Bits, 1) << (@bitSizeOf(T) - 1);
        const payload_mask: Bits = if (T == f32) 0x003f_ffff else 0x0007_ffff_ffff_ffff;
        const qnan: T = @bitCast(@as(Bits, if (T == f32) 0x7fc12345 else 0x7ff8123456789abc));
        const snan: T = @bitCast(@as(Bits, if (T == f32) 0x7f812345 else 0x7ff0123456789abc));
        const tiny: T = @bitCast(@as(Bits, 1));
        const pred_half: T = std.math.nextAfter(T, 0.5, 0.0);
        const limit: T = if (T == f32) 0x1p23 else 0x1p52;
        const pre_limit = limit - 0.5;
        const inf = std.math.inf(T);
        const values = [_]T{ -0.0, 0.0, -0.5, 0.5, -1.5, 1.5, -2.5, 2.5, -pred_half, pred_half, -tiny, tiny, -pre_limit, pre_limit, -limit, limit, -inf, inf, qnan, snan };
        const exp_fl = [_]T{ -0.0, 0.0, -1.0, 0.0, -2.0, 1.0, -3.0, 2.0, -1.0, 0.0, -1.0, 0.0, -limit, limit - 1.0, -limit, limit, -inf, inf, qnan, snan };
        const exp_ce = [_]T{ -0.0, 0.0, -0.0, 1.0, -1.0, 2.0, -2.0, 3.0, -0.0, 1.0, -0.0, 1.0, -(limit - 1.0), limit, -limit, limit, -inf, inf, qnan, snan };
        const exp_tr = [_]T{ -0.0, 0.0, -0.0, 0.0, -1.0, 1.0, -2.0, 2.0, -0.0, 0.0, -0.0, 0.0, -(limit - 1.0), limit - 1.0, -limit, limit, -inf, inf, qnan, snan };
        const exp_ro = [_]T{ -0.0, 0.0, -1.0, 1.0, -2.0, 2.0, -3.0, 3.0, -0.0, 0.0, -0.0, 0.0, -limit, limit, -limit, limit, -inf, inf, qnan, snan };
        const exp_te = [_]T{ -0.0, 0.0, -0.0, 0.0, -2.0, 2.0, -2.0, 2.0, -0.0, 0.0, -0.0, 0.0, -limit, limit, -limit, limit, -inf, inf, qnan, snan };
        inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |n| {
            const D = z.Block(T, .{ .fixed = n });
            for (0..values.len) |start| {
                var input: [n]T = undefined;
                for (&input, 0..) |*slot, lane| slot.* = values[(start + lane) % values.len];
                std.mem.doNotOptimizeAway(&input);
                const fl: [n]T = D.floor(input);
                const ce: [n]T = D.ceil(input);
                const tr: [n]T = D.trunc(input);
                const ro: [n]T = D.round(input);
                const te: [n]T = D.roundTiesEven(input);
                for (0..n) |lane| {
                    const idx = (start + lane) % values.len;
                    try std.testing.expectEqual(@as(Bits, @bitCast(exp_te[idx])), @as(Bits, @bitCast(te[lane])));
                    if (idx == values.len - 1) {
                        for ([_]T{ fl[lane], ce[lane], tr[lane], ro[lane] }) |v_out| {
                            try std.testing.expect(std.math.isNan(v_out));
                            try std.testing.expectEqual(@as(Bits, @bitCast(snan)) & (sign | payload_mask), @as(Bits, @bitCast(v_out)) & (sign | payload_mask));
                        }
                    } else {
                        try std.testing.expectEqual(@as(Bits, @bitCast(exp_fl[idx])), @as(Bits, @bitCast(fl[lane])));
                        try std.testing.expectEqual(@as(Bits, @bitCast(exp_ce[idx])), @as(Bits, @bitCast(ce[lane])));
                        try std.testing.expectEqual(@as(Bits, @bitCast(exp_tr[idx])), @as(Bits, @bitCast(tr[lane])));
                        try std.testing.expectEqual(@as(Bits, @bitCast(exp_ro[idx])), @as(Bits, @bitCast(ro[lane])));
                    }
                }
            }
        }
    }
}
