const std = @import("std");
const z = @import("../root.zig");

fn bitPayloads(comptime T: type) [8]@Int(.unsigned, @bitSizeOf(T)) {
    return if (@sizeOf(T) == 4)
        .{ 0x8000_0000, 0x7fc1_2345, 0xffc0_0123, 0, 0xffff_ffff, 0x7f80_0000, 0xff80_0000, 0x7f80_0001 }
    else
        .{ 0x8000_0000_0000_0000, 0x7ff8_1234_5678_9abc, 0xfff8_00ab_cdef_0123, 0, 0xffff_ffff_ffff_ffff, 0x7ff0_0000_0000_0000, 0xfff0_0000_0000_0000, 0x7ff0_0000_0000_0001 };
}

noinline fn verifyWide128(comptime T: type) !void {
    const U = @Int(.unsigned, @bitSizeOf(T));
    const lanes = 16 / @sizeOf(T);
    const D = z.Block(T, .{ .fixed = lanes });
    const payloads = bitPayloads(T);
    const fills = [_]U{ 0, payloads[0], payloads[1], payloads[2] };

    for (0..2) |bank| {
        var input_bits: [lanes]U = undefined;
        for (&input_bits, 0..) |*v, lane| v.* = payloads[(lane + 4 * bank) % payloads.len];
        std.mem.doNotOptimizeAway(&input_bits);
        const input: D.V = @bitCast(input_bits);

        for (0..(@as(usize, 1) << lanes)) |raw_bits| {
            var pred_vals: [lanes]T = undefined;
            var exp_compact: [lanes]U = @splat(0);
            var count: usize = 0;
            for (0..lanes) |lane| {
                const active = (raw_bits & (@as(usize, 1) << @intCast(lane))) != 0;
                pred_vals[lane] = if (active) 1 else 0;
                if (active) {
                    exp_compact[count] = input_bits[lane];
                    count += 1;
                }
            }
            std.mem.doNotOptimizeAway(&pred_vals);
            const dirty_bits: u64 = @as(u64, raw_bits) | ~((@as(u64, 1) << lanes) - 1);
            const fill_bits = fills[raw_bits % fills.len];
            const fill: T = @bitCast(fill_bits);
            var exp_expand: [lanes]U = @splat(fill_bits);
            var rank: usize = 0;
            for (0..lanes) |lane| {
                if ((raw_bits & (@as(usize, 1) << @intCast(lane))) != 0) {
                    exp_expand[lane] = input_bits[rank];
                    rank += 1;
                }
            }

            const masks = [_]D.Mask{
                D.Mask.fromBits(dirty_bits),
                D.ne(D.load(&pred_vals), D.splat(0)),
            };
            for (masks) |mask| {
                try std.testing.expectEqual(@as(u64, raw_bits), mask.toBits());
                try std.testing.expectEqual(count, mask.count());
                const compacted: [lanes]U = @bitCast(D.compress(mask, input));
                try std.testing.expectEqualSlices(U, &exp_compact, &compacted);

                const sentinel: U = std.math.maxInt(U) / 3;
                var roomy: [lanes + 3]U = @splat(sentinel);
                const written = D.compressStore(@ptrCast(&roomy), mask, input);
                try std.testing.expectEqual(count, written);
                try std.testing.expectEqualSlices(U, exp_compact[0..count], roomy[0..count]);
                for (roomy[count..]) |w| try std.testing.expectEqual(sentinel, w);

                const reg_exp: [lanes]U = @bitCast(D.expand(mask, input, fill));
                const mem_exp: [lanes]U = @bitCast(D.expandLoad(@as([]const T, @ptrCast(&input_bits))[0..count], mask, fill));
                try std.testing.expectEqualSlices(U, &exp_expand, &reg_exp);
                try std.testing.expectEqualSlices(U, &exp_expand, &mem_exp);
            }
        }
    }
}

test "128-bit dword and qword compress/compressStore/expand/expandLoad match scalar across all masks" {
    inline for (.{ u32, i32, f32, u64, i64, f64 }) |T| try verifyWide128(T);
}

test "128-bit dword and qword compress/compressStore/expand/expandLoad evaluate at comptime" {
    inline for (.{ u32, i32, f32, u64, i64, f64 }) |T| {
        const ok = comptime blk: {
            const U = @Int(.unsigned, @bitSizeOf(T));
            const lanes = 16 / @sizeOf(T);
            const D = z.Block(T, .{ .fixed = lanes });
            const payloads = bitPayloads(T);
            var raw: [lanes]U = undefined;
            for (&raw, 0..) |*v, i| v.* = payloads[i];
            const input: D.V = @bitCast(raw);
            const fill: T = @bitCast(payloads[7]);
            const bits: u64 = if (lanes == 4) 0b1010 else 0b10;
            const mask = D.Mask.fromBits(bits);
            const compacted: [lanes]U = @bitCast(D.compress(mask, input));
            var stored: [lanes]U = @splat(0x55);
            const written = D.compressStore(@ptrCast(&stored), mask, input);
            const expanded: [lanes]U = @bitCast(D.expand(mask, @bitCast(compacted), fill));
            const loaded: [lanes]U = @bitCast(D.expandLoad(@as([]const T, @ptrCast(&stored))[0..written], mask, fill));
            var pass = written == @popCount(bits);
            for (0..written) |i| pass = pass and compacted[i] == stored[i];
            for (written..lanes) |i| pass = pass and compacted[i] == 0 and stored[i] == 0x55;
            for (0..lanes) |i| {
                const want: U = if ((bits & (@as(u64, 1) << @intCast(i))) != 0) raw[i] else payloads[7];
                pass = pass and expanded[i] == want and loaded[i] == want;
            }
            break :blk pass;
        };
        try std.testing.expect(ok);
    }
}

noinline fn verifyPairwisePair(comptime T: type, comptime U: type, comptime n: usize) !void {
    const D = z.Block(T, .{ .fixed = n });
    const Bits = @Int(.unsigned, @bitSizeOf(T));
    const min_v = std.math.minInt(T);
    const max_v = std.math.maxInt(T);
    const edges = [_]T{
        min_v,                                         min_v,
        max_v,                                         max_v,
        min_v,                                         max_v,
        max_v,                                         min_v,
        0,                                             0,
        @bitCast(@as(Bits, 1)),                        @bitCast(@as(Bits, std.math.maxInt(Bits))),
        @bitCast(@as(Bits, std.math.maxInt(Bits))),    @bitCast(@as(Bits, 0)),
        @bitCast(@as(Bits, 1) << (@bitSizeOf(T) - 1)), @bitCast((@as(Bits, 1) << (@bitSizeOf(T) - 1)) - 1),
    };
    var state: u64 = 0x9e37_79b9_7f4a_7c15;
    for (0..32) |iter| {
        var input: [n]T = undefined;
        for (&input, 0..) |*slot, i| {
            if (iter < 16) {
                slot.* = edges[(iter * 2 + i) % edges.len];
            } else {
                state = state *% 6364136223846793005 +% 1442695040888963407;
                slot.* = @bitCast(@as(Bits, @truncate(state >> 17)));
            }
        }
        std.mem.doNotOptimizeAway(&input);
        const actual: [n / 2]U = D.pairwiseWideningAdd(U, input);
        for (actual, 0..) |got, i| {
            const expected: U = @as(U, input[2 * i]) + @as(U, input[2 * i + 1]);
            try std.testing.expectEqual(expected, got);
        }
    }
}

test "pairwiseWideningAdd matches exact scalar sums for every legal type pair and width" {
    inline for (.{ 2, 4, 8, 16, 32, 64 }) |n| {
        inline for (.{ u16, u32, u64 }) |U| try verifyPairwisePair(u8, U, n);
        inline for (.{ i16, i32, i64 }) |U| try verifyPairwisePair(i8, U, n);
        inline for (.{ u32, u64 }) |U| try verifyPairwisePair(u16, U, n);
        inline for (.{ i32, i64 }) |U| try verifyPairwisePair(i16, U, n);
        try verifyPairwisePair(u32, u64, n);
        try verifyPairwisePair(i32, i64, n);
    }
}

test "pairwiseWideningAdd evaluates at comptime for every legal type pair" {
    inline for (.{
        .{ u8, u16, 32 },  .{ u8, u32, 16 }, .{ u8, u64, 16 },
        .{ i8, i16, 32 },  .{ i8, i32, 16 }, .{ i8, i64, 16 },
        .{ u16, u32, 16 }, .{ u16, u64, 8 }, .{ i16, i32, 16 },
        .{ i16, i64, 8 },  .{ u32, u64, 8 }, .{ i32, i64, 8 },
    }) |case| {
        const T = case[0];
        const U = case[1];
        const n = case[2];
        const ok = comptime blk: {
            const D = z.Block(T, .{ .fixed = n });
            var input: [n]T = undefined;
            for (&input, 0..) |*slot, i| slot.* = if (i % 4 < 2) std.math.minInt(T) else std.math.maxInt(T);
            const actual: [n / 2]U = D.pairwiseWideningAdd(U, input);
            var pass = true;
            for (actual, 0..) |got, i| {
                const want: U = @as(U, input[2 * i]) + @as(U, input[2 * i + 1]);
                pass = pass and got == want;
            }
            break :blk pass;
        };
        try std.testing.expect(ok);
    }
}

noinline fn verifyDynamicShiftsAndRotates(comptime T: type, comptime n: usize) !void {
    const D = z.Block(T, .{ .fixed = n });
    const U = @Int(.unsigned, @bitSizeOf(T));
    const Shift = std.math.Log2Int(T);
    const high: U = @as(U, 1) << (@bitSizeOf(T) - 1);
    const patterns = [_]U{
        0,
        1,
        std.math.maxInt(U),
        high,
        high - 1,
        high | 1,
        high | (high >> 1),
        @truncate(@as(u64, 0xa55a_3c96_f00f_1234)),
    };
    var bits: [n]U = undefined;
    for (&bits, 0..) |*slot, i| slot.* = patterns[i % patterns.len];
    std.mem.doNotOptimizeAway(&bits);
    const value: D.V = @bitCast(@as(@Vector(n, U), bits));

    for (0..@bitSizeOf(T)) |c| {
        var count: Shift = @intCast(c);
        std.mem.doNotOptimizeAway(&count);
        const sl: [n]T = D.shiftLeft(value, count);
        const sr: [n]T = D.shiftRight(value, count);
        const rl: [n]T = D.rotateLeft(value, count);
        const rr: [n]T = D.rotateRight(value, count);
        for (bits, 0..) |b, lane| {
            const scalar: T = @bitCast(b);
            try std.testing.expectEqual(scalar << count, sl[lane]);
            try std.testing.expectEqual(scalar >> count, sr[lane]);
            try std.testing.expectEqual(std.math.rotl(U, b, count), @as(U, @bitCast(rl[lane])));
            try std.testing.expectEqual(std.math.rotr(U, b, count), @as(U, @bitCast(rr[lane])));
        }
    }
}

test "dynamic runtime shifts and rotates match scalar for every count including zero" {
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64 }) |T| {
        inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |n| {
            try verifyDynamicShiftsAndRotates(T, n);
        }
    }
}

test "shifts and rotates evaluate at comptime for every integer type" {
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64 }) |T| {
        const ok = comptime blk: {
            const n = @max(16 / @sizeOf(T), 2);
            const D = z.Block(T, .{ .fixed = n });
            const U = @Int(.unsigned, @bitSizeOf(T));
            const Shift = std.math.Log2Int(T);
            const high: U = @as(U, 1) << (@bitSizeOf(T) - 1);
            var raw: [n]U = undefined;
            for (&raw, 0..) |*slot, i| slot.* = if (i % 2 == 0) high | 0x35 else 0x5a;
            const value: D.V = @bitCast(raw);
            var pass = true;
            for ([_]Shift{ 0, 1, @bitSizeOf(T) / 2, @bitSizeOf(T) - 1 }) |c| {
                const sl: [n]T = D.shiftLeft(value, c);
                const sr: [n]T = D.shiftRight(value, c);
                const rl: [n]T = D.rotateLeft(value, c);
                const rr: [n]T = D.rotateRight(value, c);
                for (raw, 0..) |b, lane| {
                    const scalar: T = @bitCast(b);
                    pass = pass and sl[lane] == (scalar << c);
                    pass = pass and sr[lane] == (scalar >> c);
                    pass = pass and @as(U, @bitCast(rl[lane])) == std.math.rotl(U, b, c);
                    pass = pass and @as(U, @bitCast(rr[lane])) == std.math.rotr(U, b, c);
                }
            }
            break :blk pass;
        };
        try std.testing.expect(ok);
    }
}

test "mulHigh exhausts all 8-bit operand pairs at 128-bit 256-bit and 512-bit widths and comptime" {
    inline for (.{ u8, i8 }) |T| {
        inline for (.{ 16, 32, 64 }) |n| {
            const D = z.Block(T, .{ .fixed = n });
            for (0..256) |left| {
                const a: T = @bitCast(@as(u8, @intCast(left)));
                var batch: usize = 0;
                while (batch < 256) : (batch += n) {
                    var right: [n]T = undefined;
                    for (&right, 0..) |*slot, lane| slot.* = @bitCast(@as(u8, @intCast(batch + lane)));
                    std.mem.doNotOptimizeAway(&right);
                    const high: [n]T = D.mulHigh(D.splat(a), right);
                    for (right, 0..) |b, lane| {
                        const expected: T = @intCast(@divFloor(@as(i32, a) * @as(i32, b), 256));
                        try std.testing.expectEqual(expected, high[lane]);
                    }
                }
            }
        }
        const ct_ok = comptime blk: {
            const D = z.Block(T, .{ .fixed = 32 });
            const a: T = std.math.minInt(T);
            const b: T = std.math.maxInt(T);
            const res: [32]T = D.mulHigh(D.splat(a), D.splat(b));
            const want: T = @intCast(@divFloor(@as(i32, a) * @as(i32, b), 256));
            break :blk res[0] == want and res[31] == want;
        };
        try std.testing.expect(ct_ok);
    }
}

noinline fn verifyBitAndAbsOps(comptime T: type, comptime n: usize) !void {
    const D = z.Block(T, .{ .fixed = n });
    const U = @Int(.unsigned, @bitSizeOf(T));
    const high: U = @as(U, 1) << (@bitSizeOf(T) - 1);
    const patterns = [_]U{
        0,
        1,
        2,
        std.math.maxInt(U),
        std.math.maxInt(U) - 1,
        high,
        high + 1,
        high - 1,
        @truncate(@as(u64, 0x0123_4567_89ab_cdef)),
        @truncate(@as(u64, 0xfedc_ba98_7654_3210)),
        @truncate(@as(u64, 0x8000_0001_7fff_fffe)),
        @truncate(@as(u64, 0x5555_aaaa_3333_cccc)),
    };
    var state: u64 = 0x7f4a_7c15_9e37_79b9 ^ (@as(u64, @bitSizeOf(T)) << 16) ^ n;
    for (0..32) |iter| {
        var input: [n]T = undefined;
        for (&input, 0..) |*slot, i| {
            if (iter < patterns.len) {
                slot.* = @bitCast(patterns[(iter + i) % patterns.len]);
            } else {
                state = state *% 6364136223846793005 +% 1442695040888963407;
                slot.* = @bitCast(@as(U, @truncate(state >> 13)));
            }
        }
        std.mem.doNotOptimizeAway(&input);
        const abs_out: [n]T = D.saturatingAbs(input);
        const pop_out: [n]T = D.popCount(input);
        const bswap_out: [n]T = D.byteSwap(input);
        for (input, 0..) |v, i| {
            const exp_abs: T = if (@typeInfo(T).int.signedness == .unsigned)
                v
            else if (v == std.math.minInt(T))
                std.math.maxInt(T)
            else if (v < 0)
                -v
            else
                v;
            const exp_pop: T = @intCast(@popCount(@as(U, @bitCast(v))));
            const exp_bswap: T = @bitCast(@byteSwap(@as(U, @bitCast(v))));
            try std.testing.expectEqual(exp_abs, abs_out[i]);
            try std.testing.expectEqual(exp_pop, pop_out[i]);
            try std.testing.expectEqual(exp_bswap, bswap_out[i]);
        }
    }
}

test "saturatingAbs popCount and byteSwap match scalar across all integer types and widths" {
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64 }) |T| {
        inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |n| {
            try verifyBitAndAbsOps(T, n);
        }
    }
}

test "saturatingAbs exhausts all i8 values and evaluates with popCount and byteSwap at comptime" {
    inline for (.{ 8, 16, 32, 64 }) |n| {
        const D = z.Block(i8, .{ .fixed = n });
        var batch: usize = 0;
        while (batch < 256) : (batch += n) {
            var input: [n]i8 = undefined;
            for (&input, 0..) |*slot, i| slot.* = @bitCast(@as(u8, @intCast(batch + i)));
            std.mem.doNotOptimizeAway(&input);
            const actual: [n]i8 = D.saturatingAbs(input);
            for (input, actual) |v, got| {
                const want: i8 = if (v == -128) 127 else if (v < 0) -v else v;
                try std.testing.expectEqual(want, got);
            }
        }
    }
    inline for (.{ i8, i16, i32, i64 }) |T| {
        const ok = comptime blk: {
            const n = 32 / @sizeOf(T);
            const D = z.Block(T, .{ .fixed = n });
            const U = @Int(.unsigned, @bitSizeOf(T));
            var in_arr: [n]T = @splat(std.math.minInt(T));
            in_arr[1] = -1;
            if (n > 2) in_arr[2] = 0;
            if (n > 3) in_arr[3] = std.math.maxInt(T);
            const abs_res: [n]T = D.saturatingAbs(in_arr);
            const pop_res: [n]T = D.popCount(in_arr);
            const bswap_res: [n]T = D.byteSwap(in_arr);
            var pass = abs_res[0] == std.math.maxInt(T) and abs_res[1] == 1;
            pass = pass and pop_res[0] == 1 and pop_res[1] == @bitSizeOf(T);
            pass = pass and @as(U, @bitCast(bswap_res[0])) == @byteSwap(@as(U, @bitCast(in_arr[0])));
            break :blk pass;
        };
        try std.testing.expect(ok);
    }
}
