const std = @import("std");
const z = @import("root.zig");

fn integerEqual(comptime T: type, expected: T, actual: T, comptime operation: []const u8, shift: usize, lane: usize) !void {
    if (expected != actual) std.debug.print("integer op={s} type={s} shift={d} lane={d} expected={d} actual={d}\n", .{ operation, @typeName(T), shift, lane, expected, actual });
    try std.testing.expectEqual(expected, actual);
}

test "interleave and deinterleave are inverse at every supported logical width" {
    inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |n| {
        const D = z.Block(u16, .{ .fixed = n });
        var a: [n]u16 = undefined;
        var b: [n]u16 = undefined;
        for (&a, &b, 0..) |*ap, *bp, i| {
            ap.* = @intCast(i);
            bp.* = @intCast(i + n);
        }
        const low = D.interleaveLow(a, b);
        const high = D.interleaveHigh(a, b);
        const aa: [n]u16 = D.deinterleaveEven(low, high);
        const bb: [n]u16 = D.deinterleaveOdd(low, high);
        try std.testing.expectEqualSlices(u16, &a, &aa);
        try std.testing.expectEqualSlices(u16, &b, &bb);
    }
}

test "insertAndShiftRight matches scalar bit patterns at every position" {
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64, f32, f64 }) |T| {
        inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |n| try verifyInsertAndShiftRight(z.Block(T, .{ .fixed = n }));
    }
    try verifyInsertAndShiftRight(z.Block(u8, .native));
    try verifyInsertAndShiftRight(z.Block(i8, .{ .cap = 23 }));
}

test "insertAndShiftRight preserves literal bytes on both sides of the shuffle threshold" {
    const D = z.Block(u8, .{ .fixed = 32 });
    var source: [32]u8 = undefined;
    for (&source, 0..) |*byte, i| byte.* = @intCast(201 - 3 * i);
    std.mem.doNotOptimizeAway(&source);
    inline for (.{ 0, 10, 127, 128, 239, 240, 241, 255 }) |byte| {
        for (0..32) |position| {
            const actual: [32]u8 = D.insertAndShiftRight(source, @intCast(position), byte);
            for (actual, 0..) |out, i| try std.testing.expectEqual(
                @as(u8, if (i == position) byte else if (i < position) source[i] else source[i - 1]),
                out,
            );
        }
    }
}

noinline fn verifyInsertAndShiftRight(comptime D: type) !void {
    const Position = std.math.IntFittingRange(0, D.N - 1);
    const Bits = @Int(.unsigned, @bitSizeOf(D.T));
    comptime {
        if (@typeInfo(@TypeOf(D.insertAndShiftRight)).@"fn".params[1].type.? != Position)
            @compileError("insertAndShiftRight must accept the smallest integer type fitting all lane positions");
    }
    var source: [D.N]Bits = undefined;
    for (&source, 0..) |*bits, lane| bits.* = laneInputBits(D.T, lane);
    std.mem.doNotOptimizeAway(&source);
    const value: D.V = @bitCast(source);
    const insertions = [_]Bits{ laneInputBits(D.T, 0), laneInputBits(D.T, 1) ^ 0x7d };
    for (0..D.N) |position| {
        for (insertions) |inserted| {
            var expected: [D.N]Bits = undefined;
            for (&expected, 0..) |*bits, lane| {
                bits.* = if (lane < position) source[lane] else if (lane == position) inserted else source[lane - 1];
            }
            const index: Position = @intCast(position);
            const actual: [D.N]Bits = @bitCast(D.insertAndShiftRight(value, index, @bitCast(inserted)));
            errdefer std.debug.print("insertAndShiftRight type={s} lanes={d} position={d} inserted=0x{x}\n", .{ @typeName(D.T), D.N, position, inserted });
            try std.testing.expectEqualSlices(Bits, &expected, &actual);
        }
    }
}

test "insertAndShiftRight evaluates at comptime for a byte block" {
    const D = z.Block(u8, .{ .fixed = 16 });
    const value: D.V = .{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 };
    const actual: [D.N]u8 = comptime D.insertAndShiftRight(value, 7, 201);
    try std.testing.expectEqualSlices(u8, &.{ 0, 1, 2, 3, 4, 5, 6, 201, 7, 8, 9, 10, 11, 12, 13, 14 }, &actual);
}

noinline fn verifyInsertFloatSpecials(comptime F: type, comptime n: usize, specials: []const @Int(.unsigned, @bitSizeOf(F))) !void {
    const Bits = @Int(.unsigned, @bitSizeOf(F));
    const D = z.Block(F, .{ .fixed = n });
    const Pos = std.math.IntFittingRange(0, n - 1);
    var src_bits: [n]Bits = undefined;
    for (&src_bits, 0..) |*slot, i| slot.* = specials[i % specials.len];
    std.mem.doNotOptimizeAway(&src_bits);
    const vec: D.V = @bitCast(src_bits);
    for (specials) |ins_bits| {
        for (0..n) |pos| {
            const p: Pos = @intCast(pos);
            const got: [n]Bits = @bitCast(D.insertAndShiftRight(vec, p, @bitCast(ins_bits)));
            for (0..n) |lane| {
                const exp = if (lane < pos) src_bits[lane] else if (lane == pos) ins_bits else src_bits[lane - 1];
                try std.testing.expectEqual(exp, got[lane]);
            }
        }
    }
}

test "insertAndShiftRight preserves -0.0 qNaN and sNaN payloads across widths 2..64" {
    const f32_specials = [_]u32{
        0x0000_0000, // +0.0
        0x8000_0000, // -0.0
        0x7f80_0000, // +inf
        0xff80_0000, // -inf
        0x7fc1_2345, // +qNaN payload
        0xffc5_6789, // -qNaN payload
        0x7f81_2345, // +sNaN payload
        0xff81_6789, // -sNaN payload
        0x0000_0001, // +min subnormal
        0x8000_0001, // -min subnormal
    };
    const f64_specials = [_]u64{
        0x0000_0000_0000_0000, // +0.0
        0x8000_0000_0000_0000, // -0.0
        0x7ff0_0000_0000_0000, // +inf
        0xfff0_0000_0000_0000, // -inf
        0x7ff8_1234_5678_9abc, // +qNaN payload
        0xfff8_fedc_ba98_7654, // -qNaN payload
        0x7ff0_1234_5678_9abc, // +sNaN payload
        0xfff0_fedc_ba98_7654, // -sNaN payload
        0x0000_0000_0000_0001, // +min subnormal
        0x8000_0000_0000_0001, // -min subnormal
    };
    inline for (.{ 2, 4, 8, 16, 32, 64 }) |n| {
        try verifyInsertFloatSpecials(f32, n, &f32_specials);
        try verifyInsertFloatSpecials(f64, n, &f64_specials);
    }
}

test "storeWithInsert matches scalar bit patterns at every position including append" {
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64, f32, f64 }) |T| {
        inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |n| try verifyStoreWithInsert(z.Block(T, .{ .fixed = n }));
    }
    try verifyStoreWithInsert(z.Block(u8, .native));
    try verifyStoreWithInsert(z.Block(i16, .{ .cap = 5 }));
}

test "storeWithInsert runtime endpoint choices preserve the full block" {
    inline for (.{ u8, i8 }) |T| inline for (.{ 8, 16 }) |n| {
        const D = z.Block(T, .{ .fixed = n });
        var input: [n]u8 = undefined;
        for (&input, 0..) |*b, i| b.* = @intCast(0x80 + 3 * i);
        std.mem.doNotOptimizeAway(&input);
        var choices = [_]bool{ false, true, true, false };
        std.mem.doNotOptimizeAway(&choices);
        for (choices, 0..) |append, i| {
            const k: usize = if (append) n else 0;
            const byte: u8 = @intCast(i + 19);
            var result = [_]u8{0xa5} ** (n + 3);
            const value: D.V = @bitCast(input);
            D.storeWithInsert(std.mem.bytesAsSlice(T, result[1..]), value, k, @bitCast(byte));
            try std.testing.expectEqual(@as(u8, 0xa5), result[0]);
            try std.testing.expectEqual(@as(u8, 0xa5), result[n + 2]);
            for (result[1..][0 .. n + 1], 0..) |actual, lane| {
                const expected = if (lane == k) byte else input[lane - @intFromBool(lane > k)];
                try std.testing.expectEqual(expected, actual);
            }
        }
    };
}

test "storeWithInsert literal and runtime bytes include both endpoints" {
    const D = z.Block(u8, .{ .fixed = 32 });
    var src: [32]u8 = undefined;
    for (&src, 0..) |*v, i| v.* = @intCast(i + 131);
    std.mem.doNotOptimizeAway(&src);
    inline for (.{ 0, 10, 255 }) |literal| {
        var runtime: u8 = literal;
        std.mem.doNotOptimizeAway(&runtime);
        for (0..33) |k| {
            var a: [33]u8 = undefined;
            var b: [33]u8 = undefined;
            D.storeWithInsert(&a, src, k, literal);
            D.storeWithInsert(&b, src, k, runtime);
            for (a, b, 0..) |from_literal, from_runtime, j| {
                const expected: u8 = if (j == k) literal else src[j - @intFromBool(j > k)];
                try std.testing.expectEqual(expected, from_literal);
                try std.testing.expectEqual(expected, from_runtime);
            }
        }
    }
    const example = comptime blk: {
        var out: [5]u16 = undefined;
        z.Block(u16, .{ .fixed = 4 }).storeWithInsert(&out, .{ 4, 8, 12, 16 }, 2, 99);
        break :blk out;
    };
    try std.testing.expectEqualSlices(u16, &.{ 4, 8, 99, 12, 16 }, &example);
}

noinline fn verifyStoreWithInsert(comptime D: type) !void {
    const T = D.T;
    const n = D.N;
    const Bits = @Int(.unsigned, @bitSizeOf(T));
    var source: [n]Bits = undefined;
    for (&source, 0..) |*bits, lane| bits.* = laneInputBits(T, lane);
    std.mem.doNotOptimizeAway(&source);
    const value: D.V = @bitCast(source);
    const insertions = [_]Bits{ laneInputBits(T, 0), laneInputBits(T, 1) ^ 0x7d };
    const sentinel: Bits = std.math.maxInt(Bits) / 3;
    for (0..n + 1) |position| {
        for (insertions) |inserted| {
            var dst: [n + 4]T = @splat(@bitCast(sentinel));
            var expected: [dst.len]Bits = @splat(sentinel);
            const prefix = expected[1..][0 .. n + 1];
            @memcpy(prefix[0..position], source[0..position]);
            prefix[position] = inserted;
            @memcpy(prefix[position + 1 ..], source[position..]);

            D.storeWithInsert(dst[1..], value, position, @bitCast(inserted));
            const actual: [dst.len]Bits = @bitCast(dst);
            errdefer std.debug.print("storeWithInsert type={s} lanes={d} position={d} inserted=0x{x}\n", .{ @typeName(T), n, position, inserted });
            try std.testing.expectEqualSlices(Bits, &expected, &actual);
        }
    }
}

test "compress expand preserve order signed zeros and NaN payload bits" {
    const D = z.Block(f32, .{ .fixed = 4 });
    const input: D.V = .{ -0.0, 10, @bitCast(@as(u32, 0x7fc12345)), 20 };
    const mask = D.Mask.fromBits(0b0101);
    const compacted = D.compress(mask, input);
    const packed_bits: [4]u32 = @bitCast(compacted);
    const restored_bits: [4]u32 = @bitCast(D.expand(mask, compacted, 0));
    try std.testing.expectEqualSlices(u32, &.{ 0x80000000, 0x7fc12345, 0, 0 }, &packed_bits);
    try std.testing.expectEqualSlices(u32, &.{ 0x80000000, 0, 0x7fc12345, 0 }, &restored_bits);
}

test "128-bit dword and qword compress compressStore expand and expandLoad preserve all masks and float payloads" {
    inline for (.{ u32, i32, f32, u64, i64, f64 }) |T| {
        const n = 16 / @sizeOf(T);
        const D = z.Block(T, .{ .fixed = n });
        const U = @Int(.unsigned, @bitSizeOf(T));
        const input_bits: [n]U = if (n == 4)
            .{ 0x8000_0000, 0x7fc1_2345, 0x7f81_2345, 0xff80_0000 }
        else
            .{ 0x8000_0000_0000_0000, 0x7ff0_1234_5678_9abc };
        const fill_bits: U = if (n == 4) 0xffc5_6789 else 0xfff8_1234_5678_9abc;
        const sentinel: U = if (n == 4) 0xa55a_5aa5 else 0xa55a_5aa5_c33c_3cc3;
        const input: D.V = @bitCast(input_bits);
        const fill: T = @bitCast(fill_bits);

        for (0..(@as(usize, 1) << n)) |b| {
            inline for (.{ false, true }) |use_pred| {
                var pred_in: [n]i32 = undefined;
                for (&pred_in, 0..) |*slot, i| slot.* = if ((b & (@as(usize, 1) << @intCast(i))) != 0) 1 else -1;
                std.mem.doNotOptimizeAway(&pred_in);
                const P = z.Block(i32, .{ .fixed = n });
                const mask: D.Mask = if (use_pred)
                    .{ .lanes = P.gt(P.load(&pred_in), P.splat(0)).lanes }
                else
                    D.Mask.fromBits(@as(u64, b) | (~@as(u64, 0) << n));

                var exp_compact: [n]U = @splat(0);
                var exp_expand: [n]U = @splat(fill_bits);
                var count: usize = 0;
                for (0..n) |lane| {
                    if ((b & (@as(usize, 1) << @intCast(lane))) == 0) continue;
                    exp_compact[count] = input_bits[lane];
                    exp_expand[lane] = input_bits[count];
                    count += 1;
                }

                const compacted: [n]U = @bitCast(D.compress(mask, input));
                try std.testing.expectEqualSlices(U, &exp_compact, &compacted);

                var stored: [n + 2]U = @splat(sentinel);
                const written = D.compressStore(@ptrCast(&stored), mask, input);
                try std.testing.expectEqual(count, written);
                try std.testing.expectEqualSlices(U, exp_compact[0..count], stored[0..count]);
                for (stored[count..]) |w| try std.testing.expectEqual(sentinel, w);

                const expanded: [n]U = @bitCast(D.expand(mask, input, fill));
                const loaded: [n]U = @bitCast(D.expandLoad(@as([]const T, @ptrCast(&input_bits))[0..count], mask, fill));
                try std.testing.expectEqualSlices(U, &exp_expand, &expanded);
                try std.testing.expectEqualSlices(U, &exp_expand, &loaded);
            }
        }
    }
}

test "expand and expandLoad match scalar lane ranks for every element type and width" {
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64, f32, f64 }) |T| {
        inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |n| try verifyExpandLoad(T, n);
    }
}

fn checkByteRanks(comptime T: type, comptime n: usize, bits: u32, fill: T) !void {
    const D = z.Block(T, .{ .fixed = n });
    var dense: [n]T = undefined;
    for (&dense, 0..) |*value, i| value.* = @bitCast(@as(u8, @intCast(149 + 3 * i)));
    const mask = D.Mask.fromBits(bits);
    var expected: [n]T = @splat(fill);
    for (&expected, 0..) |*value, lane| {
        const bit = @as(u32, 1) << @intCast(lane);
        if (bits & bit != 0) value.* = dense[@popCount(bits & (bit - 1))];
    }
    const reg: [n]T = D.expand(mask, dense, fill);
    const memory: [n]T = D.expandLoad(dense[0..@popCount(bits)], mask, fill);
    try std.testing.expectEqualSlices(T, &expected, &reg);
    try std.testing.expectEqualSlices(T, &expected, &memory);
}

fn verifyWordBlock(comptime T: type, comptime n: usize, bits: u16, fill: T, use_predicate: bool) !void {
    const D = z.Block(T, .{ .fixed = n });
    const U = u16;
    var input_bits: [n]U = undefined;
    for (&input_bits, 0..) |*v, lane| {
        v.* = switch (lane) {
            0 => 0x8000,
            1 => 0xffff,
            2 => 0x0000,
            3 => 0x7fff,
            else => @truncate(0x1357 +% @as(u16, @intCast(lane)) *% 0x246b),
        };
    }
    var pred_vals: [n]T = undefined;
    for (&pred_vals, 0..) |*v, lane| {
        const active = (bits & (@as(u16, 1) << @intCast(lane))) != 0;
        v.* = if (active) @bitCast(@as(U, 1)) else 0;
    }
    const input: D.V = @bitCast(input_bits);
    const mask = if (use_predicate)
        D.ne(D.load(&pred_vals), D.splat(0))
    else
        D.Mask.fromBits(@as(u64, bits) | ~((@as(u64, 1) << n) - 1));

    var exp_compact: [n]U = @splat(0);
    var exp_expand: [n]U = @splat(@bitCast(fill));
    var count: usize = 0;
    for (0..n) |lane| {
        if ((bits & (@as(u16, 1) << @intCast(lane))) == 0) continue;
        exp_compact[count] = input_bits[lane];
        exp_expand[lane] = input_bits[count];
        count += 1;
    }

    try std.testing.expectEqual(@as(u64, bits), mask.toBits());
    try std.testing.expectEqual(count, mask.count());

    const compacted: [n]U = @bitCast(D.compress(mask, input));
    try std.testing.expectEqualSlices(U, &exp_compact, &compacted);

    const sentinel: U = 0xa55a;
    var roomy: [n + 3]U = @splat(sentinel);
    const written = D.compressStore(@ptrCast(&roomy), mask, input);
    try std.testing.expectEqual(count, written);
    try std.testing.expectEqualSlices(U, exp_compact[0..count], roomy[0..count]);
    for (roomy[count..]) |word| try std.testing.expectEqual(sentinel, word);

    const reg_exp: [n]U = @bitCast(D.expand(mask, input, fill));
    const mem_exp: [n]U = @bitCast(D.expandLoad(@as([]const T, @ptrCast(&input_bits))[0..count], mask, fill));
    try std.testing.expectEqualSlices(U, &exp_expand, &reg_exp);
    try std.testing.expectEqualSlices(U, &exp_expand, &mem_exp);
}

test "word compress, compressStore, expand, and expandLoad match scalar across masks" {
    inline for (.{ u16, i16 }) |T| {
        const fills = [_]T{ 0, @bitCast(@as(u16, 0x5a3c)), @bitCast(@as(u16, 0x8000)), @bitCast(@as(u16, 0xffff)) };
        // Exhaustive all 256 masks for 8-lane blocks (both fromBits and predicate paths).
        for (0..256) |b| {
            const bits: u16 = @intCast(b);
            try verifyWordBlock(T, 8, bits, fills[b % fills.len], false);
            try verifyWordBlock(T, 8, bits, fills[(b + 1) % fills.len], true);
        }
        // Exhaustive all 65,536 masks for 16-lane blocks via fromBits, plus all
        // rotated contiguous lengths and edge patterns via predicate masks.
        for (0..65_536) |b| {
            const bits: u16 = @intCast(b);
            try verifyWordBlock(T, 16, bits, fills[b % fills.len], false);
        }
        for ([_]u16{ 0, 1, 0x8000, 0x8001, 0x00ff, 0xff00, 0xa55a, 0x5aa5, 0xfffe, 0xffff }) |bits| {
            for (fills) |fill| try verifyWordBlock(T, 16, bits, fill, true);
        }
        for (1..16) |count| {
            const low: u16 = (@as(u16, 1) << @intCast(count)) - 1;
            for (0..16) |start| {
                try verifyWordBlock(T, 16, std.math.rotl(u16, low, start), fills[(count + start) % fills.len], true);
            }
        }
    }
}

test "word compress, compressStore, expand, and expandLoad evaluate at comptime" {
    inline for (.{ u16, i16 }) |T| inline for (.{ 8, 16 }) |n| {
        const check = comptime blk: {
            const D = z.Block(T, .{ .fixed = n });
            const bits: u16 = if (n == 8) 0b1011_0101 else 0b1010_0111_0101_1011;
            const fill: T = @bitCast(@as(u16, 0x55aa));
            var raw: [n]u16 = undefined;
            for (&raw, 0..) |*v, i| v.* = 0x1000 + @as(u16, @intCast(i));
            const input: D.V = @bitCast(raw);
            const mask = D.Mask.fromBits(bits);
            const compacted: [n]u16 = @bitCast(D.compress(mask, input));
            var stored: [n]u16 = @splat(0xbeef);
            const count = D.compressStore(@ptrCast(&stored), mask, input);
            const expanded: [n]u16 = @bitCast(D.expand(mask, @bitCast(compacted), fill));
            const loaded: [n]u16 = @bitCast(D.expandLoad(@as([]const T, @ptrCast(&stored))[0..count], mask, fill));
            var ok = count == @popCount(bits);
            for (0..count) |i| ok = ok and compacted[i] == stored[i];
            for (count..n) |i| ok = ok and compacted[i] == 0 and stored[i] == 0xbeef;
            for (0..n) |i| {
                const want: u16 = if ((bits & (@as(u16, 1) << @intCast(i))) != 0) raw[i] else 0x55aa;
                ok = ok and expanded[i] == want and loaded[i] == want;
            }
            break :blk ok;
        };
        try std.testing.expect(check);
    };
}

test "byte expand and expandLoad preserve rank across eight-byte groups" {
    inline for (.{ 8, 16 }) |n| {
        for (0..(@as(usize, 1) << n)) |bits| {
            try checkByteRanks(u8, n, @intCast(bits), 0);
            try checkByteRanks(i8, n, @intCast(bits), -91);
        }
    }
    // Cover every combination of the four group counts and vary positions within a group.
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
        try checkByteRanks(u8, 32, bits, 0);
        try checkByteRanks(i8, 32, bits, -91);
    }
}

fn laneInputBits(comptime T: type, lane: usize) @Int(.unsigned, @bitSizeOf(T)) {
    const Bits = @Int(.unsigned, @bitSizeOf(T));
    return switch (lane) {
        0 => @as(Bits, 1) << (@bitSizeOf(T) - 1),
        1 => switch (T) {
            f32 => 0x7fc1_2345,
            f64 => 0x7ff8_0000_0001_2345,
            else => std.math.maxInt(Bits),
        },
        else => @truncate(@as(u64, lane) *% 0x9e37_79b9_21a3_cdef),
    };
}

noinline fn verifyExpandLoad(comptime T: type, comptime n: usize) !void {
    const D = z.Block(T, .{ .fixed = n });
    const Bits = @Int(.unsigned, @bitSizeOf(T));
    const fill_bits: Bits = switch (T) {
        f32 => 0xffc5_4321,
        f64 => 0xfff8_0000_0005_4321,
        else => std.math.maxInt(Bits) / 3,
    };
    var src_bits: [n]Bits = undefined;
    for (&src_bits, 0..) |*value, lane| value.* = laneInputBits(T, lane);
    const dwords8 = n == 8 and @sizeOf(T) == 4;
    const dwords4 = n == 4 and @sizeOf(T) == 4;
    const qwords4 = n == 4 and @sizeOf(T) == 8;
    const qwords2 = n == 2 and @sizeOf(T) == 8;
    if (dwords8 or dwords4 or qwords4 or qwords2) std.mem.doNotOptimizeAway(&src_bits);
    const src: [n]T = @bitCast(src_bits);
    const all = std.math.maxInt(@Int(.unsigned, n));
    const highest = @as(u64, 1) << (n - 1);
    const masks: []const u64 = if (dwords8)
        &@as([256]u64, std.simd.iota(u64, 256))
    else if (dwords4 or qwords4)
        &@as([16]u64, std.simd.iota(u64, 16))
    else if (qwords2)
        &@as([4]u64, std.simd.iota(u64, 4))
    else
        &.{ 0, 1, highest, 0xa55a_c33c_9669_f005 & all, all };
    for (masks) |bits| {
        const count: usize = @popCount(bits);
        var expected: [n]Bits = undefined;
        for (&expected, 0..) |*value, lane| {
            const bit = @as(u64, 1) << @intCast(lane);
            const rank: usize = @popCount(bits & (bit - 1));
            value.* = if (bits & bit != 0) src_bits[rank] else fill_bits;
        }
        const mask = D.Mask.fromBits(bits);
        const fill: T = @bitCast(fill_bits);
        const reg: [n]Bits = @bitCast(D.expand(mask, src, fill));
        const memory: [n]Bits = @bitCast(D.expandLoad(src[0..count], mask, fill));
        try std.testing.expectEqualSlices(Bits, &expected, &reg);
        try std.testing.expectEqualSlices(Bits, &expected, &memory);
    }
}

test "integer builtins and rotations match scalar bit semantics for every type" {
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64 }) |T| {
        inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |n| try verifyIntegerWidth(T, n);
    }
}

noinline fn verifyIntegerWidth(comptime T: type, comptime n: usize) !void {
    const D = z.Block(T, .{ .fixed = n });
    const U = @Int(.unsigned, @bitSizeOf(T));
    const Shift = std.math.Log2Int(T);
    const high: U = @as(U, 1) << (@bitSizeOf(T) - 1);
    const patterns = [_]U{ 0, 1, std.math.maxInt(U), 0x55, high, std.math.maxInt(U) - 1, high | 1, 0xaa };
    var bits: [n]U = undefined;
    for (&bits, 0..) |*value, lane| value.* = patterns[lane % patterns.len];
    const value: D.V = @bitCast(@as(@Vector(n, U), bits));
    const counts: [n]T = D.popCount(value);
    const leading: [n]T = D.clz(value);
    const trailing: [n]T = D.ctz(value);
    const bytes: [n]T = D.byteSwap(value);
    const reversed: [n]T = D.bitReverse(value);
    for (bits, 0..) |b, i| {
        try std.testing.expectEqual(@as(T, @intCast(@popCount(b))), counts[i]);
        try std.testing.expectEqual(@as(T, @intCast(@clz(b))), leading[i]);
        try std.testing.expectEqual(@as(T, @intCast(@ctz(b))), trailing[i]);
        try std.testing.expectEqual(@as(U, @byteSwap(b)), @as(U, @bitCast(bytes[i])));
        try std.testing.expectEqual(@as(U, @bitReverse(b)), @as(U, @bitCast(reversed[i])));
    }
    for (0..@bitSizeOf(T)) |count| {
        const rotated_left: [n]T = D.rotateLeft(value, @intCast(count));
        const rotated_right: [n]T = D.rotateRight(value, @intCast(count));
        const shifted_left: [n]T = D.shiftLeft(value, @intCast(count));
        const shifted_right: [n]T = D.shiftRight(value, @intCast(count));
        for (bits, 0..) |b, i| {
            try integerEqual(U, std.math.rotl(U, b, @as(Shift, @intCast(count))), @as(U, @bitCast(rotated_left[i])), "rotateLeft", count, i);
            try integerEqual(U, std.math.rotr(U, b, @as(Shift, @intCast(count))), @as(U, @bitCast(rotated_right[i])), "rotateRight", count, i);
            const scalar: T = @bitCast(b);
            try integerEqual(T, scalar << @as(Shift, @intCast(count)), shifted_left[i], "shiftLeft", count, i);
            try integerEqual(T, scalar >> @as(Shift, @intCast(count)), shifted_right[i], "shiftRight", count, i);
        }
    }
}

test "saturating and widening operations preserve integer boundaries" {
    const D = z.Block(i8, .{ .fixed = 4 });
    const a: D.V = .{ -128, -100, 100, 127 };
    const b: D.V = .{ -1, 100, 100, 1 };
    const added: [4]i8 = D.saturatingAdd(a, b);
    const subtracted: [4]i8 = D.saturatingSub(a, b);
    const magnitude: [4]i8 = D.saturatingAbs(a);
    const multiplied: [4]i16 = D.wideningMul(i16, a, b);
    const paired: [2]i16 = D.pairwiseWideningAdd(i16, a);
    try std.testing.expectEqualSlices(i8, &.{ -128, 0, 127, 127 }, &added);
    try std.testing.expectEqualSlices(i8, &.{ -127, -128, 0, 126 }, &subtracted);
    try std.testing.expectEqualSlices(i8, &.{ 127, 100, 100, 127 }, &magnitude);
    try std.testing.expectEqualSlices(i16, &.{ 128, -10000, 10000, 127 }, &multiplied);
    try std.testing.expectEqualSlices(i16, &.{ -228, 227 }, &paired);
}

test "floating operations define fused rounding NaNs zeros and rounding direction" {
    inline for (.{ f32, f64 }) |T| {
        const D = z.Block(T, .{ .fixed = 4 });
        const Bits = @Int(.unsigned, @bitSizeOf(T));
        const a: D.V = .{ std.math.nan(T), -0.0, 0.0, std.math.nan(T) };
        const b: D.V = .{ 2, 0.0, -0.0, std.math.nan(T) };
        const minimum: [4]T = D.minNumber(a, b);
        const maximum: [4]T = D.maxNumber(a, b);
        try std.testing.expectEqual(@as(T, 2), minimum[0]);
        try std.testing.expectEqual(@as(T, 2), maximum[0]);
        for (1..3) |i| {
            try std.testing.expectEqual(@as(Bits, 1) << (@bitSizeOf(T) - 1), @as(Bits, @bitCast(minimum[i])));
            try std.testing.expectEqual(@as(Bits, 0), @as(Bits, @bitCast(maximum[i])));
        }
        try std.testing.expect(std.math.isNan(minimum[3]) and std.math.isNan(maximum[3]));
        const values: D.V = .{ -1.5, -0.5, 0.5, 1.5 };
        const rounded: [4]T = D.round(values);
        const floored: [4]T = D.floor(values);
        const ceiled: [4]T = D.ceil(values);
        const truncated: [4]T = D.trunc(values);
        const roots: [4]T = D.sqrt(.{ 0, 1, 4, 9 });
        try std.testing.expectEqualSlices(T, &.{ -2, -1, 1, 2 }, &rounded);
        try std.testing.expectEqualSlices(T, &.{ -2, -1, 0, 1 }, &floored);
        try std.testing.expectEqualSlices(T, &.{ -1, 0, 1, 2 }, &ceiled);
        try std.testing.expectEqualSlices(T, &.{ -1, 0, 0, 1 }, &truncated);
        try std.testing.expectEqualSlices(T, &.{ 0, 1, 2, 3 }, &roots);
        const zeros: D.V = .{ -0.0, 0.0, -std.math.nextAfter(T, 0.5, 0), std.math.nextAfter(T, 0.5, 0) };
        const z_bits = [4]Bits{ @as(Bits, 1) << (@bitSizeOf(T) - 1), 0, @as(Bits, 1) << (@bitSizeOf(T) - 1), 0 };
        try std.testing.expectEqualSlices(Bits, &z_bits, &@as([4]Bits, @bitCast(D.round(zeros))));
        try std.testing.expectEqualSlices(Bits, &z_bits, &@as([4]Bits, @bitCast(D.trunc(zeros))));
        const fused: [4]T = D.fusedMulAdd(.{ 1.000001, 3, -5, 0 }, .{ 1.000001, 7, 9, 3 }, .{ -1.000002, 2, 4, -0.0 });
        const aa = [_]T{ 1.000001, 3, -5, 0 };
        const bb = [_]T{ 1.000001, 7, 9, 3 };
        const cc = [_]T{ -1.000002, 2, 4, -0.0 };
        for (fused, 0..) |value, i| try std.testing.expectEqual(@as(Bits, @bitCast(@mulAdd(T, aa[i], bb[i], cc[i]))), @as(Bits, @bitCast(value)));
    }
}
