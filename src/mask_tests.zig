const std = @import("std");
const builtin = @import("builtin");
const Block = @import("block.zig").Block;
const qword = @import("ops/compact_qword_x86.zig");

fn check(comptime Element: type) !void {
    const D = Block(Element, .{ .fixed = 4 });
    const M = D.MaskAvx2;
    const Other = struct {
        pub const T = D.T;
        pub const N = D.N;
        pub const V = D.V;
        pub const Mask = @import("mask.zig").Of(@This());
    };
    try std.testing.expect(M != D.Mask);
    try std.testing.expect(D != Other);
    try std.testing.expect(M != @import("mask.zig").QwordAvx2(Other));
    try std.testing.expect(M != D.rebind(if (Element == u64) i64 else u64).MaskAvx2);
    for (0..16) |bits| {
        const mask = M.fromBits(0xffffffffffffff00 | bits);
        try std.testing.expectEqual(@as(u64, bits), mask.toBits());
        try std.testing.expectEqual(@as(usize, @popCount(@as(u4, @intCast(bits)))), mask.count());
        try std.testing.expectEqual(@as(?usize, if (bits == 0) null else @ctz(bits)), mask.first());
        try std.testing.expectEqual(bits != 0, mask.any());
        try std.testing.expectEqual(bits == 15, mask.all());
        try std.testing.expectEqual(@as(u64, bits ^ 15), mask.invert().toBits());
        try std.testing.expectEqual(@as(u64, bits), M.fromMask(mask.toMask()).toBits());
        const result: [4]Element = mask.select(@splat(7), @splat(3));
        for (result, 0..) |value, lane| try std.testing.expectEqual(@as(Element, if (bits & (@as(usize, 1) << @intCast(lane)) != 0) 7 else 3), value);
        for (0..16) |other_bits| {
            const other = M.fromBits(other_bits);
            try std.testing.expectEqual(@as(u64, bits & other_bits), mask.andWith(other).toBits());
            try std.testing.expectEqual(@as(u64, bits | other_bits), mask.orWith(other).toBits());
            try std.testing.expectEqual(@as(u64, bits ^ other_bits), mask.xorWith(other).toBits());
        }
        const words = [4]u64{ 0x8000000000000000, 0x7ff0000000000001, 0xffffffffffffffff, 0x7ff800000000beef };
        const input: D.V = @bitCast(words);
        const expected: [4]u64 = @bitCast(D.compress(mask.toMask(), input));
        if (comptime qword.supported(Element, 4)) {
            try std.testing.expectEqual(expected, @as([4]u64, @bitCast(D.compressMaskAvx2(mask, input))));
            var output: [8]Element = @bitCast(@as([8]u64, @splat(0xa55a55aa12345678)));
            try std.testing.expectEqual(mask.count(), D.compressStoreMaskAvx2(&output, mask, input));
            const actual: [8]u64 = @bitCast(output);
            try std.testing.expectEqualSlices(u64, expected[0..mask.count()], actual[0..mask.count()]);
            for (actual[mask.count()..]) |word| try std.testing.expectEqual(@as(u64, 0xa55a55aa12345678), word);
        }
    }
    try std.testing.expect(M.splat(true).all());
    try std.testing.expect(!M.splat(false).any());
    const lhs: D.V = @bitCast([4]u64{ 0, 0x8000000000000000, 0x7ff0000000000001, 0xffffffffffffffff });
    const rhs: D.V = @bitCast([4]u64{ 0, 0, 0x7ff8000000000001, 0x123456789abcdef });
    try std.testing.expectEqual(D.eq(lhs, rhs).toBits(), M.eq(lhs, rhs).toBits());
    try std.testing.expectEqual(D.ne(lhs, rhs).toBits(), M.ne(lhs, rhs).toBits());
    try std.testing.expectEqual(D.lt(lhs, rhs).toBits(), M.lt(lhs, rhs).toBits());
    try std.testing.expectEqual(D.le(lhs, rhs).toBits(), M.le(lhs, rhs).toBits());
    try std.testing.expectEqual(D.gt(lhs, rhs).toBits(), M.gt(lhs, rhs).toBits());
    try std.testing.expectEqual(D.ge(lhs, rhs).toBits(), M.ge(lhs, rhs).toBits());
    // Legal mutation of original public lanes must not leave a stale cache.
    var legacy = D.Mask.fromBits(0);
    legacy.lanes[2] = true;
    try std.testing.expectEqual(@as(u64, 4), legacy.toBits());
    try std.testing.expectEqual(@as(u64, 4), M.fromMask(legacy).toBits());
}

test "experimental qword mask full Boolean laws descriptor identity and NaN predicates" {
    try check(u64);
    try check(i64);
    try check(f64);
}

test "experimental qword mask comptime semantics" {
    const D = Block(u64, .{ .fixed = 4 });
    const result = comptime D.MaskAvx2.ne(.{ 0, 2, 0, 4 }, @splat(0));
    try std.testing.expectEqual(@as(u64, 10), result.toBits());
    try std.testing.expectEqual(@as(usize, 2), result.count());
    try std.testing.expectEqual(@as(?usize, 1), result.first());
    if (comptime qword.supported(u64, 4)) {
        const packed_result = comptime D.compressMaskAvx2(result, .{ 1, 2, 3, 4 });
        try std.testing.expectEqual([4]u64{ 2, 4, 0, 0 }, @as([4]u64, packed_result));
    }
}

fn guard(comptime T: type) !void {
    const D = Block(T, .{ .fixed = 4 });
    const linux = std.os.linux;
    const page = std.heap.pageSize();
    const address = linux.mmap(null, page * 2, .{ .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    if (linux.errno(address) != .SUCCESS) return error.MmapFailed;
    const raw: [*]u8 = @ptrFromInt(address);
    defer _ = linux.munmap(raw, page * 2);
    try std.testing.expectEqual(@as(usize, 0), linux.mprotect(raw + page, page, .{}));
    for (0..16) |bits| {
        var predicate: [4]T = undefined;
        for (&predicate, 0..) |*lane, i| lane.* = if (bits & (@as(usize, 1) << @intCast(i)) != 0) 1 else 0;
        for ([_]bool{ false, true }) |from_predicate| {
            const mask = if (from_predicate)
                D.MaskAvx2.ne(D.load(&predicate), @splat(0))
            else
                D.MaskAvx2.fromBits(bits);
            try std.testing.expectEqual(@as(u64, bits), mask.toBits());
            const count = mask.count();
            const dst: [*]T = @ptrCast(@alignCast(raw + page - count * 8));
            for ([_]usize{ count, count + 4 }) |capacity| {
                const words = [4]u64{ 0x8000000000000000, 0x7ff0000000000001, 0xffffffffffffffff, 0x7ff800000000beef };
                try std.testing.expectEqual(count, D.compressStoreMaskAvx2(dst[0..capacity], mask, @bitCast(words)));
                var rank: usize = 0;
                for (words, 0..) |word, lane| {
                    if (bits & (@as(usize, 1) << @intCast(lane)) != 0) {
                        try std.testing.expectEqual(word, @as(u64, @bitCast(dst[rank])));
                        rank += 1;
                    }
                }
            }
        }
    }
}

fn scalarReview(comptime T: type) !void {
    const D = Block(T, .{ .fixed = 4 });
    const M = D.MaskAvx2;
    const corpus = [_]u64{
        0,                  0x8000000000000000, 1,                  0xffffffffffffffff,
        0x7fffffffffffffff, 0x7ff0000000000000, 0xfff0000000000000, 0x7ff0000000000001,
        0x7ff800000000beef, 0xfff8000000000001, 0x0010000000000000, 0x000fffffffffffff,
    };
    for (corpus) |a_bits| {
        for (corpus) |b_bits| {
            const a: T = @bitCast(a_bits);
            const b: T = @bitCast(b_bits);
            const lhs: D.V = .{ a, b, a, b };
            const rhs: D.V = .{ b, a, a, b };
            const la: [4]T = lhs;
            const ra: [4]T = rhs;
            inline for (.{ "eq", "ne", "lt", "le", "gt", "ge" }) |name| {
                var expected: u64 = 0;
                for (la, ra, 0..) |x, y, lane| {
                    const hit = if (comptime std.mem.eql(u8, name, "eq")) x == y else if (comptime std.mem.eql(u8, name, "ne")) x != y else if (comptime std.mem.eql(u8, name, "lt")) x < y else if (comptime std.mem.eql(u8, name, "le")) x <= y else if (comptime std.mem.eql(u8, name, "gt")) x > y else x >= y;
                    expected |= @as(u64, @intFromBool(hit)) << @intCast(lane);
                }
                const mask = @field(M, name)(lhs, rhs);
                try std.testing.expectEqual(expected, mask.toBits());
                const selected: [4]u64 = @bitCast(mask.select(lhs, rhs));
                var packed_words: [4]u64 = @splat(0);
                var rank: usize = 0;
                for (0..4) |lane| {
                    const hit = expected & (@as(u64, 1) << @intCast(lane)) != 0;
                    try std.testing.expectEqual(@as(u64, @bitCast(if (hit) la[lane] else ra[lane])), selected[lane]);
                    if (hit) {
                        packed_words[rank] = @bitCast(la[lane]);
                        rank += 1;
                    }
                }
                if (comptime qword.supported(T, 4)) {
                    try std.testing.expectEqual(packed_words, @as([4]u64, @bitCast(D.compressMaskAvx2(mask, lhs))));
                }
            }
        }
    }
}

test "experimental qword mask independent scalar predicates and bitwise selection" {
    try scalarReview(u64);
    try scalarReview(i64);
    try scalarReview(f64);
}

test "experimental qword mask comptime exact store and legacy ABI" {
    const D = Block(u64, .{ .fixed = 4 });
    if (builtin.cpu.arch == .x86_64) {
        try std.testing.expectEqual(@as(usize, 1), @sizeOf(D.Mask));
        try std.testing.expectEqual(@as(usize, 1), @alignOf(D.Mask));
        try std.testing.expectEqual(@as(usize, 4), @sizeOf(D.MaskAvx2));
        try std.testing.expectEqual(@as(usize, 4), @alignOf(D.MaskAvx2));
    }
    if (comptime qword.supported(u64, 4)) {
        const output = comptime blk: {
            var dst = [_]u64{99} ** 5;
            const n = D.compressStoreMaskAvx2(&dst, D.MaskAvx2.fromBits(10), .{ 1, 2, 3, 4 });
            if (n != 2) @compileError("wrong comptime count");
            break :blk dst;
        };
        try std.testing.expectEqual([5]u64{ 2, 4, 99, 99, 99 }, output);
    }
}

test "experimental qword mask exact stores preserve inaccessible suffix" {
    if (comptime builtin.os.tag != .linux or !qword.supported(u64, 4)) return error.SkipZigTest;
    try guard(u64);
    try guard(i64);
    try guard(f64);
}

fn MaskRuntime(comptime T: type, comptime N: usize) type {
    const D = Block(T, .{ .fixed = N });
    return struct {
        noinline fn eqFirst(a: D.V, b: D.V) ?usize {
            return D.eq(a, b).first();
        }
        noinline fn eqCount(a: D.V, b: D.V) usize {
            return D.eq(a, b).count();
        }
        noinline fn eqToBits(a: D.V, b: D.V) u64 {
            return D.eq(a, b).toBits();
        }
        noinline fn eqAny(a: D.V, b: D.V) bool {
            return D.eq(a, b).any();
        }
        noinline fn eqAll(a: D.V, b: D.V) bool {
            return D.eq(a, b).all();
        }
        noinline fn bitsFirst(bits: u64) ?usize {
            return D.Mask.fromBits(bits).first();
        }
        noinline fn bitsCount(bits: u64) usize {
            return D.Mask.fromBits(bits).count();
        }
        noinline fn bitsRoundtrip(bits: u64) u64 {
            return D.Mask.fromBits(bits).toBits();
        }
    };
}

fn checkMaskPattern(comptime T: type, comptime N: usize, raw_bits: u64) !void {
    const D = Block(T, .{ .fixed = N });
    const R = MaskRuntime(T, N);
    const valid_mask: u64 = if (N == 64) std.math.maxInt(u64) else (@as(u64, 1) << N) - 1;
    const expected_bits = raw_bits & valid_mask;
    const expected_first: ?usize = if (expected_bits == 0) null else @ctz(expected_bits);
    const expected_count: usize = @popCount(expected_bits);

    var a_arr: [N]T = undefined;
    var b_arr: [N]T = undefined;
    for (0..N) |i| {
        const hit = (expected_bits & (@as(u64, 1) << @intCast(i))) != 0;
        a_arr[i] = @intCast((i % 60) + 1);
        b_arr[i] = if (hit) a_arr[i] else @intCast((i % 60) + 65);
    }
    const va: D.V = a_arr;
    const vb: D.V = b_arr;

    // Exercise real vector-comparison predicate path AND fromBits path (with high garbage bits).
    const noisy = raw_bits | ~valid_mask;
    try std.testing.expectEqual(expected_first, R.eqFirst(va, vb));
    try std.testing.expectEqual(expected_count, R.eqCount(va, vb));
    try std.testing.expectEqual(expected_bits, R.eqToBits(va, vb));
    try std.testing.expectEqual(expected_bits != 0, R.eqAny(va, vb));
    try std.testing.expectEqual(expected_bits == valid_mask, R.eqAll(va, vb));
    try std.testing.expectEqual(expected_first, R.bitsFirst(noisy));
    try std.testing.expectEqual(expected_count, R.bitsCount(noisy));
    try std.testing.expectEqual(expected_bits, R.bitsRoundtrip(noisy));
}

fn checkMaskWidth(comptime T: type, comptime N: usize) !void {
    if (comptime N <= 8) {
        for (0..(@as(usize, 1) << N)) |bits| try checkMaskPattern(T, N, bits);
        return;
    }
    // Empty, all-ones, alternating, every single bit, and every two-bit pair (first = min(i, j)).
    try checkMaskPattern(T, N, 0);
    try checkMaskPattern(T, N, std.math.maxInt(u64));
    try checkMaskPattern(T, N, 0x5555_5555_5555_5555);
    try checkMaskPattern(T, N, 0xaaaa_aaaa_aaaa_aaaa);
    for (0..N) |i| {
        const bi = @as(u64, 1) << @intCast(i);
        try checkMaskPattern(T, N, bi);
        try checkMaskPattern(T, N, ~bi);
        var j = i + 1;
        while (j < N) : (j += if (N == 64) 3 else 1) {
            try checkMaskPattern(T, N, bi | (@as(u64, 1) << @intCast(j)));
        }
    }
    // Direct Mask.lanes mutation visibility.
    const D = Block(T, .{ .fixed = N });
    var mutated = D.Mask.splat(false);
    try std.testing.expectEqual(@as(?usize, null), mutated.first());
    mutated.lanes[N - 1] = true;
    try std.testing.expectEqual(@as(?usize, N - 1), mutated.first());
    try std.testing.expectEqual(@as(usize, 1), mutated.count());
    mutated.lanes[N / 2] = true;
    try std.testing.expectEqual(@as(?usize, N / 2), mutated.first());
    try std.testing.expectEqual(@as(usize, 2), mutated.count());
}

test "Mask first, count, toBits, fromBits, any, all across widths and bit patterns" {
    inline for (.{ u8, i8 }) |T| {
        inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |N| try checkMaskWidth(T, N);
    }
    inline for (.{ u16, i16 }) |T| {
        inline for (.{ 1, 2, 4, 8, 16, 32 }) |N| try checkMaskWidth(T, N);
    }
    inline for (.{ u32, i32 }) |T| {
        inline for (.{ 1, 2, 4, 8, 16 }) |N| try checkMaskWidth(T, N);
    }
    inline for (.{ u64, i64 }) |T| {
        inline for (.{ 1, 2, 4, 8 }) |N| try checkMaskWidth(T, N);
    }
    // Float mask predicates (including NaN non-equality).
    inline for (.{ f32, f64 }) |F| {
        inline for (.{ 2, 4, 8 }) |N| {
            const D = Block(F, .{ .fixed = N });
            const nan = std.math.nan(F);
            var a: [N]F = @splat(nan);
            var b: [N]F = @splat(nan);
            try std.testing.expectEqual(@as(?usize, null), D.eq(a, b).first());
            a[N - 1] = -0.0;
            b[N - 1] = 0.0;
            try std.testing.expectEqual(@as(?usize, N - 1), D.eq(a, b).first());
            try std.testing.expectEqual(@as(usize, 1), D.eq(a, b).count());
        }
    }
}

test "Mask first, count, toBits, fromBits comptime evaluation" {
    inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |N| {
        const D = Block(u8, .{ .fixed = N });
        const empty = comptime D.Mask.fromBits(0);
        try std.testing.expectEqual(@as(?usize, null), comptime empty.first());
        try std.testing.expectEqual(@as(usize, 0), comptime empty.count());
        const hi_bit = @as(u64, 1) << (N - 1);
        const single = comptime D.Mask.fromBits(hi_bit);
        try std.testing.expectEqual(@as(?usize, N - 1), comptime single.first());
        try std.testing.expectEqual(@as(usize, 1), comptime single.count());
        try std.testing.expectEqual(hi_bit, comptime single.toBits());
    }
}

test "legacy four-lane qword mask preserves public lanes mutation and bitwise operations" {
    inline for (.{ u64, i64, f64 }) |T| {
        const D = Block(T, .{ .fixed = 4 });
        const dense_bits = [4]u64{
            0x8000000000000000,
            0x7ff8000000012345,
            0x0000000000000001,
            0xfff8000000054321,
        };
        const dense: D.V = @bitCast(dense_bits);
        const fill_bits: u64 = 0x7ff800000000beef;
        const fill: T = @bitCast(fill_bits);
        for (0..16) |bits| {
            const base = D.Mask.fromBits(0xffffffffffffff00 | bits);
            try std.testing.expectEqual(@as(u64, bits), base.toBits());
            // Direct mutation of Mask.lanes must remain visible to toBits/select/expand.
            inline for (0..4) |flip_lane| {
                var mask = base;
                mask.lanes[flip_lane] = !mask.lanes[flip_lane];
                const flipped: u64 = bits ^ (@as(u64, 1) << flip_lane);
                try std.testing.expectEqual(flipped, mask.toBits());
                try std.testing.expectEqual(@as(usize, @popCount(flipped)), mask.count());
                try std.testing.expectEqual(D.Mask.fromBits(flipped).invert().toBits(), mask.invert().toBits());
                try std.testing.expectEqual(flipped & 0b1010, mask.andWith(D.Mask.fromBits(0b1010)).toBits());
                try std.testing.expectEqual(flipped | 0b0101, mask.orWith(D.Mask.fromBits(0b0101)).toBits());
                try std.testing.expectEqual(flipped ^ 0b1100, mask.xorWith(D.Mask.fromBits(0b1100)).toBits());
                var expected_sel: [4]u64 = undefined;
                var expected_exp: [4]u64 = undefined;
                var rank: usize = 0;
                for (0..4) |lane| {
                    const active = (flipped & (@as(u64, 1) << @intCast(lane))) != 0;
                    expected_sel[lane] = if (active) dense_bits[lane] else fill_bits;
                    expected_exp[lane] = if (active) blk: {
                        const v = dense_bits[rank];
                        rank += 1;
                        break :blk v;
                    } else fill_bits;
                }
                const actual_sel: [4]u64 = @bitCast(D.select(mask, dense, @splat(fill)));
                const actual_exp: [4]u64 = @bitCast(D.expand(mask, dense, fill));
                try std.testing.expectEqual(expected_sel, actual_sel);
                try std.testing.expectEqual(expected_exp, actual_exp);
            }
        }
        // Predicate constructors -> select / expand / toBits round-trip.
        const a: D.V = @bitCast([4]u64{ 0, 1, 2, 3 });
        const b: D.V = @bitCast([4]u64{ 1, 1, 3, 2 });
        const lt_mask = D.lt(a, b);
        try std.testing.expectEqual(@as(u64, 0b0101), lt_mask.toBits());
        try std.testing.expectEqual([4]u64{ dense_bits[0], fill_bits, dense_bits[2], fill_bits }, @as([4]u64, @bitCast(D.select(lt_mask, dense, @splat(fill)))));
        try std.testing.expectEqual([4]u64{ dense_bits[0], fill_bits, dense_bits[1], fill_bits }, @as([4]u64, @bitCast(D.expand(lt_mask, dense, fill))));
    }
}
