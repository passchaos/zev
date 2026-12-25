const std = @import("std");
const z = @import("../root.zig");
const equal = std.testing.expectEqual;

const all_int_types = .{ u8, i8, u16, i16, u32, i32, u64, i64 };

fn scalarWrappingSum(comptime T: type, src: []const T) T {
    var acc: T = 0;
    for (src) |v| acc +%= v;
    return acc;
}

fn checkBoth(comptime T: type, src: []const T) !void {
    const expected = scalarWrappingSum(T, src);
    try equal(expected, z.sumOrderedAs(T, T, src, .wrapping));
    try equal(expected, z.sumTreeAs(T, T, src, .wrapping));
}

fn fillPattern(comptime T: type, dst: []T, pattern: usize) void {
    const U = @Int(.unsigned, @bitSizeOf(T));
    const hi = std.math.maxInt(T);
    const lo = std.math.minInt(T);
    const high_bit: U = @as(U, 1) << (@bitSizeOf(T) - 1);
    for (dst, 0..) |*slot, i| {
        slot.* = switch (pattern) {
            0 => @bitCast(@as(U, @truncate((@as(u64, @intCast(i)) *% 0x9e3779b97f4a7c15) ^ 0xd1b54a32d192ed03))),
            1 => hi,
            2 => lo,
            3 => if (i % 2 == 0) hi else lo,
            4 => @bitCast(high_bit),
            else => @bitCast(@as(U, @truncate(0xFF00_00FF_55AA_A55A ^ (@as(u64, @intCast(i)) *% 0x10001)))),
        };
    }
}

test "same-width wrapping sums cover all 8 integer types, overflow boundaries, and alignments 0..31" {
    const boundary_lengths = [_]usize{
        0,   1,    2,    3,    4,    5,    6,    7,    8,    9,    14,  15,  16,  17,
        23,  24,   25,   30,   31,   32,   33,   34,   47,   48,   49,  62,  63,  64,
        65,  79,   80,   81,   95,   96,   97,   126,  127,  128,  129, 159, 160, 161,
        191, 192,  193,  254,  255,  256,  257,  319,  320,  321,  383, 384, 385, 510,
        511, 512,  513,  519,  520,  521,  543,  544,  545,  639,  640, 641, 767, 768,
        769, 1023, 1024, 1025, 2047, 2048, 2049, 4095, 4096, 4097,
    };

    inline for (all_int_types) |T| {
        var buf: [4097 + 32]T align(64) = undefined;
        for (0..6) |pattern| {
            fillPattern(T, &buf, pattern);
            // Sweep all 32 starting element offsets (0..31), covering every 32B/16B
            // misalignment residue for u8/i8 (32), u16/i16 (16), u32/i32 (8), u64/i64 (4).
            for (0..32) |offset| {
                for (boundary_lengths) |len| {
                    try checkBoth(T, buf[offset..][0..len]);
                }
            }
        }
    }
}

test "same-width wrapping sums verify explicit wraparound boundaries for all 8 integer types" {
    inline for (all_int_types) |T| {
        const hi = std.math.maxInt(T);
        const lo = std.math.minInt(T);
        const one: T = 1;
        const neg_one: T = @as(T, 0) -% 1;

        // Core two's complement modular identities across tiny and vector sizes.
        try equal(lo, z.sumOrderedAs(T, T, &.{ hi, one }, .wrapping));
        try equal(lo, z.sumTreeAs(T, T, &.{ hi, one }, .wrapping));
        try equal(hi, z.sumOrderedAs(T, T, &.{ lo, neg_one }, .wrapping));
        try equal(hi, z.sumTreeAs(T, T, &.{ lo, neg_one }, .wrapping));
        try equal(@as(T, 0), z.sumOrderedAs(T, T, &.{ lo, lo }, .wrapping));
        try equal(@as(T, 0), z.sumTreeAs(T, T, &.{ lo, lo }, .wrapping));
        try equal(@as(T, 0), z.sumOrderedAs(T, T, &.{ hi, one, lo }, .wrapping));
        try equal(@as(T, 0), z.sumTreeAs(T, T, &.{ hi, one, lo }, .wrapping));

        // Carry-isolation stress across 16/32/64-bit horizontal reductions:
        // lanes summing to 0xFFFF/0xFF00 must not leak carries into adjacent lanes.
        var dense: [600]T align(64) = undefined;
        @memset(&dense, hi);
        for ([_]usize{ 1, 2, 3, 4, 7, 8, 15, 16, 31, 32, 33, 64, 128, 256, 512, 599 }) |len| {
            try checkBoth(T, dense[0..len]);
            try checkBoth(T, dense[1..][0..len]);
        }
    }
}

test "same-width wrapping sums single-lane sweeps catch dropped or doubled lanes" {
    const sweep_lengths = [_]usize{
        1,   2,   3,   4,   5,   6,   7,  8,  9,   15,  16,  17,  24,
        31,  32,  33,  48,  63,  64,  65, 96, 127, 128, 129, 255, 256,
        257, 511, 512, 513, 528, 543,
    };

    inline for (all_int_types) |T| {
        const U = @Int(.unsigned, @bitSizeOf(T));
        const probe_values = [_]T{
            1,
            std.math.maxInt(T),
            std.math.minInt(T),
            @bitCast(@as(U, 1) << (@bitSizeOf(T) - 1)),
        };
        var buf: [544 + 32]T align(64) = undefined;
        const offsets = [_]usize{ 0, 1, 3, 7, 15, 31 };
        for (offsets) |offset| {
            for (sweep_lengths) |len| {
                const slice = buf[offset..][0..len];
                @memset(slice, 0);
                // Sweep every single lane for lengths <= 65 and near every mask/head/tail
                // transition on longer buffers.
                const full_sweep = len <= 65;
                for (0..len) |idx| {
                    if (!full_sweep and idx >= 40 and idx + 40 < len and (idx & 31) != 0 and (idx & 31) != 31) continue;
                    const val = probe_values[idx % probe_values.len];
                    slice[idx] = val;
                    try equal(val, z.sumOrderedAs(T, T, slice, .wrapping));
                    try equal(val, z.sumTreeAs(T, T, slice, .wrapping));
                    slice[idx] = 0;
                }
            }
        }
    }
}

test "same-width wrapping sums are bit-identical between signed and unsigned types" {
    inline for (.{ .{ u8, i8 }, .{ u16, i16 }, .{ u32, i32 }, .{ u64, i64 } }) |pair| {
        const U = pair[0];
        const I = pair[1];
        var raw: [1050]U align(64) = undefined;
        fillPattern(U, &raw, 0);
        const signed: []const I = @ptrCast(&raw);
        for ([_]usize{ 0, 1, 3, 7, 8, 15, 16, 31, 32, 33, 64, 128, 256, 512, 513, 1024, 1025 }) |len| {
            for ([_]usize{ 0, 1, 5, 17 }) |off| {
                const u_ord = z.sumOrderedAs(U, U, raw[off..][0..len], .wrapping);
                const u_tree = z.sumTreeAs(U, U, raw[off..][0..len], .wrapping);
                const i_ord: U = @bitCast(z.sumOrderedAs(I, I, signed[off..][0..len], .wrapping));
                const i_tree: U = @bitCast(z.sumTreeAs(I, I, signed[off..][0..len], .wrapping));
                try equal(u_ord, u_tree);
                try equal(u_ord, i_ord);
                try equal(u_ord, i_tree);
            }
        }
    }
}

test "same-width wrapping sums support comptime evaluation for all 8 integer types" {
    comptime {
        @setEvalBranchQuota(500_000);
        for (all_int_types) |T| {
            var arr: [65]T = undefined;
            fillPattern(T, &arr, 0);
            for ([_]usize{ 0, 1, 2, 3, 4, 7, 8, 15, 16, 31, 32, 33, 64, 65 }) |len| {
                const expected = scalarWrappingSum(T, arr[0..len]);
                try equal(expected, z.sumOrderedAs(T, T, arr[0..len], .wrapping));
                try equal(expected, z.sumTreeAs(T, T, arr[0..len], .wrapping));
            }
            const wrap = [_]T{ std.math.maxInt(T), 1, std.math.minInt(T), @as(T, 0) -% 1 };
            const expected_wrap = scalarWrappingSum(T, &wrap);
            try equal(expected_wrap, z.sumOrderedAs(T, T, &wrap, .wrapping));
            try equal(expected_wrap, z.sumTreeAs(T, T, &wrap, .wrapping));
        }
    }
}
