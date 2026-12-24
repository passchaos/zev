const std = @import("std");
const z = @import("../root.zig");

fn referenceCompress(comptime T: type, comptime lanes: usize, values: [lanes]T, bits: u32) [lanes]T {
    var expected: [lanes]T = @splat(0);
    var out: usize = 0;
    for (0..lanes) |lane| {
        if ((bits & (@as(u32, 1) << @intCast(lane))) != 0) {
            expected[out] = values[lane];
            out += 1;
        }
    }
    return expected;
}

fn makeByteInput(comptime T: type, comptime lanes: usize) [lanes]T {
    var values: [lanes]T = undefined;
    for (&values, 0..) |*slot, i| {
        // Distinct non-zero bit patterns spanning signed and unsigned boundaries.
        const byte: u8 = @intCast(1 + ((i * 7 + 19) % 255));
        slot.* = @bitCast(byte);
    }
    return values;
}

fn checkCompressMaskBits(comptime T: type, comptime lanes: usize, values: [lanes]T, bits: u32) !void {
    const D = z.Block(T, .{ .fixed = lanes });
    const v: D.V = values;
    const mask = D.Mask.fromBits(bits);
    const actual: [lanes]T = D.compress(mask, v);
    const expected = referenceCompress(T, lanes, values, bits);
    try std.testing.expectEqualSlices(T, &expected, &actual);
}

test "byte register compress matches scalar oracle exhaustively for 8 and 16 lanes" {
    inline for (.{ u8, i8 }) |T| {
        const values8 = makeByteInput(T, 8);
        for (0..256) |bits| {
            try checkCompressMaskBits(T, 8, values8, @intCast(bits));
        }
        const values16 = makeByteInput(T, 16);
        for (0..65536) |bits| {
            try checkCompressMaskBits(T, 16, values16, @intCast(bits));
        }
    }
}

test "byte register compress 32 lanes covers all group counts, boundaries, and random masks" {
    inline for (.{ u8, i8 }) |T| {
        const values = makeByteInput(T, 32);

        // All 9^4 = 6561 combinations of the four 8-byte group population counts.
        for (0..9 * 9 * 9 * 9) |shape| {
            var counts = shape;
            var bits: u32 = 0;
            for (0..4) |group| {
                const n = counts % 9;
                counts /= 9;
                const low: u8 = @truncate((@as(u16, 1) << @intCast(n)) - 1);
                const rotated = std.math.rotl(u8, low, shape + 3 * group);
                bits |= @as(u32, rotated) << @intCast(8 * group);
            }
            try checkCompressMaskBits(T, 32, values, bits);
        }

        // Boundary and structural masks.
        const special = [_]u32{
            0x0000_0000, 0xffff_ffff, 0x0000_ffff, 0xffff_0000,
            0x0000_00ff, 0x0000_ff00, 0x00ff_0000, 0xff00_0000,
            0x5555_5555, 0xaaaa_aaaa, 0x0f0f_0f0f, 0xf0f0_f0f0,
            0x8000_0001, 0x0001_8000, 0x0001_0000, 0x0000_8000,
        };
        for (special) |bits| try checkCompressMaskBits(T, 32, values, bits);
        for (0..32) |bit| {
            try checkCompressMaskBits(T, 32, values, @as(u32, 1) << @intCast(bit));
            try checkCompressMaskBits(T, 32, values, ~(@as(u32, 1) << @intCast(bit)));
        }

        // Deterministic PRNG sweep across arbitrary bit patterns and input values.
        var prng = std.Random.DefaultPrng.init(0x9e37_79b9_7f4a_7c15);
        const rng = prng.random();
        for (0..4096) |_| {
            var rand_vals: [32]T = undefined;
            rng.bytes(std.mem.sliceAsBytes(&rand_vals));
            try checkCompressMaskBits(T, 32, rand_vals, rng.int(u32));
        }
    }
}

test "byte register compress works with comparison predicate masks" {
    inline for (.{ u8, i8 }) |T| {
        inline for (.{ 8, 16, 32 }) |lanes| {
            const D = z.Block(T, .{ .fixed = lanes });
            var prng = std.Random.DefaultPrng.init(0x517c_c1b7_2722_0a95 ^ lanes);
            const rng = prng.random();
            for (0..256) |_| {
                var arr: [lanes]T = undefined;
                rng.bytes(std.mem.sliceAsBytes(&arr));
                const v: D.V = arr;
                const thresh: T = @bitCast(rng.int(u8));

                var exp_gt: [lanes]T = @splat(0);
                var exp_lt: [lanes]T = @splat(0);
                var exp_eq: [lanes]T = @splat(0);
                var g: usize = 0;
                var l: usize = 0;
                var e: usize = 0;
                for (arr) |x| {
                    if (x > thresh) {
                        exp_gt[g] = x;
                        g += 1;
                    }
                    if (x < thresh) {
                        exp_lt[l] = x;
                        l += 1;
                    }
                    if (x == thresh) {
                        exp_eq[e] = x;
                        e += 1;
                    }
                }
                const got_gt: [lanes]T = D.compress(D.gt(v, D.splat(thresh)), v);
                const got_lt: [lanes]T = D.compress(D.lt(v, D.splat(thresh)), v);
                const got_eq: [lanes]T = D.compress(D.eq(v, D.splat(thresh)), v);
                try std.testing.expectEqualSlices(T, &exp_gt, &got_gt);
                try std.testing.expectEqualSlices(T, &exp_lt, &got_lt);
                try std.testing.expectEqualSlices(T, &exp_eq, &got_eq);
            }
        }
    }
}

test "byte register compress preserves comptime evaluation" {
    comptime {
        @setEvalBranchQuota(20_000);
        for (.{ u8, i8 }) |T| {
            for (.{ 8, 16, 32 }) |lanes| {
                const D = z.Block(T, .{ .fixed = lanes });
                const values = makeByteInput(T, lanes);
                const bits: u32 = @truncate(@as(u32, 0xa53c_69f1));
                const actual: [lanes]T = D.compress(D.Mask.fromBits(bits), values);
                const expected = referenceCompress(T, lanes, values, bits);
                if (!std.mem.eql(T, &expected, &actual)) @compileError("comptime byte compress mismatch");
            }
        }
    }
}
