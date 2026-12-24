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
