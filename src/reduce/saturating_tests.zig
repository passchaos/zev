const std = @import("std");
const z = @import("../root.zig");
const equal = std.testing.expectEqual;

const unsigned_pairs = .{
    .{ u8, u8 },
    .{ u8, u16 },
    .{ u8, u32 },
    .{ u8, u64 },
    .{ u16, u16 },
    .{ u16, u32 },
    .{ u16, u64 },
    .{ u32, u32 },
    .{ u32, u64 },
    .{ u64, u64 },
};

fn oracle(comptime T: type, comptime Acc: type, src: []const T) Acc {
    var total: u128 = 0;
    for (src) |v| total += v;
    const lim: u128 = std.math.maxInt(Acc);
    return @intCast(@min(total, lim));
}

fn checkBoth(comptime T: type, comptime Acc: type, src: []const T) !void {
    const exp = oracle(T, Acc, src);
    try equal(exp, z.sumOrderedAs(T, Acc, src, .saturating));
    try equal(exp, z.sumTreeAs(T, Acc, src, .saturating));
}

test "unsigned saturating sums cover all 10 valid (T, Acc) pairs across alignments and lengths" {
    const lengths = [_]usize{
        0,   1,   2,   3,   4,   5,   6,   7,   8,   9,   15,  16,   17,
        31,  32,  33,  47,  48,  63,  64,  65,  127, 128, 129, 255,  256,
        257, 511, 512, 513, 1023, 1024, 1025, 2047, 2048, 2049, 4095, 4096, 4097,
    };
    inline for (unsigned_pairs) |pair| {
        const T = pair[0];
        const Acc = pair[1];
        var buf: [4097 + 8]T align(64) = undefined;
        // Pattern 0: zeros; 1: pseudo-random full range; 2: high-bit set; 3: small non-saturating.
        for (0..4) |pat| {
            var seed: u64 = 0x9e37_79b9_7f4a_7c15 +% (@as(u64, pat) *% 0xbf58_476d_1ce4_e5b9);
            for (&buf, 0..) |*slot, i| {
                seed ^= seed << 13;
                seed ^= seed >> 7;
                seed ^= seed << 17;
                slot.* = switch (pat) {
                    0 => 0,
                    1 => @truncate(seed),
                    2 => @as(T, 1) << (@bitSizeOf(T) - 1),
                    else => if (Acc == u8) @intFromBool(i % 64 == 0) else @intFromBool(i % 2 == 0),
                };
            }
            for (0..8) |off| {
                for (lengths) |len| {
                    try checkBoth(T, Acc, buf[off..][0..len]);
                }
            }
        }
    }
}

test "unsigned saturating sums preserve every single lane contribution across all 10 pairs" {
    inline for (unsigned_pairs) |pair| {
        const T = pair[0];
        const Acc = pair[1];
        var buf: [264]T align(64) = @splat(0);
        const val: T = if (T == u8) 173 else @as(T, 1) << (@bitSizeOf(T) - 2);
        for (0..4) |off| {
            for ([_]usize{ 1, 7, 8, 15, 16, 31, 32, 33, 63, 64, 65, 127, 128, 129, 255, 256 }) |len| {
                const src = buf[off..][0..len];
                @memset(src, 0);
                // Sweep single nonzero elements across every index up to len (sampled when len > 65).
                for (0..len) |idx| {
                    if (len > 65 and idx >= 40 and idx + 40 < len and idx % 7 != 0) continue;
                    src[idx] = val;
                    try checkBoth(T, Acc, src);
                    src[idx] = 0;
                }
            }
        }
    }
}

test "unsigned saturating sums hit exact maxInt(Acc)-1, maxInt(Acc), maxInt(Acc)+1 thresholds" {
    // 1) Same-width pairs: u8->u8, u16->u16, u32->u32, u64->u64
    inline for (.{ u8, u16, u32, u64 }) |T| {
        const hi = std.math.maxInt(T);
        const half = hi / 2;
        var buf: [4099]T align(64) = undefined;
        for ([_]usize{ 2, 3, 4, 7, 8, 15, 16, 31, 32, 33, 64, 128, 256, 512, 1024, 2048, 4097 }) |len| {
            const src = buf[1..][0..len];
            // Spread across first and last element: exact max-1, exact max, exact max+1.
            @memset(src, 0);
            src[0] = half;
            src[len - 1] = half;
            try equal(hi - 1, z.sumOrderedAs(T, T, src, .saturating));
            try equal(hi - 1, z.sumTreeAs(T, T, src, .saturating));
            src[len - 1] = half + 1;
            try equal(hi, z.sumOrderedAs(T, T, src, .saturating));
            try equal(hi, z.sumTreeAs(T, T, src, .saturating));
            src[len - 1] = half + 2;
            try equal(hi, z.sumOrderedAs(T, T, src, .saturating));
            try equal(hi, z.sumTreeAs(T, T, src, .saturating));

            // Single-lane exact max-1, max, max+1 at index 0 + index (if len >= 33, same AVX2 lane!).
            @memset(src, 0);
            src[0] = hi - 1;
            try equal(hi - 1, z.sumOrderedAs(T, T, src, .saturating));
            src[len - 1] = 1;
            try equal(hi, z.sumOrderedAs(T, T, src, .saturating));
            if (len >= 3) {
                src[len / 2] = 1;
                try equal(hi, z.sumOrderedAs(T, T, src, .saturating));
                try equal(hi, z.sumTreeAs(T, T, src, .saturating));
            }
        }
    }

    // 2) u8 -> u16 exact thresholds (257 * 255 = 65535 == maxInt(u16)), crossing 2048B threshold
    {
        var buf: [4096]u8 align(64) = @splat(0);
        for (0..257) |i| buf[i * 15] = 255;
        buf[0] = 254;
        try equal(@as(u16, 65534), z.sumOrderedAs(u8, u16, &buf, .saturating));
        try equal(@as(u16, 65534), z.sumTreeAs(u8, u16, &buf, .saturating));
        buf[0] = 255;
        try equal(@as(u16, 65535), z.sumOrderedAs(u8, u16, &buf, .saturating));
        try equal(@as(u16, 65535), z.sumTreeAs(u8, u16, &buf, .saturating));
        buf[4095] = 1;
        try equal(@as(u16, 65535), z.sumOrderedAs(u8, u16, &buf, .saturating));
        try equal(@as(u16, 65535), z.sumTreeAs(u8, u16, &buf, .saturating));
    }

    // 3) u16 -> u32 exact thresholds (65537 * 65535 = 4,294,967,295 == maxInt(u32)),
    //    crossing the 32768-element (64 KiB) VPMADDWD flush boundary!
    {
        const allocator = std.testing.allocator;
        const buf = try allocator.alloc(u16, 65540);
        defer allocator.free(buf);
        @memset(buf, 65535);
        buf[0] = 65534;
        try equal(@as(u32, std.math.maxInt(u32) - 1), z.sumOrderedAs(u16, u32, buf[0..65537], .saturating));
        try equal(@as(u32, std.math.maxInt(u32) - 1), z.sumTreeAs(u16, u32, buf[0..65537], .saturating));
        buf[0] = 65535;
        try equal(@as(u32, std.math.maxInt(u32)), z.sumOrderedAs(u16, u32, buf[0..65537], .saturating));
        try equal(@as(u32, std.math.maxInt(u32)), z.sumTreeAs(u16, u32, buf[0..65537], .saturating));
        try equal(@as(u32, std.math.maxInt(u32)), z.sumOrderedAs(u16, u32, buf[0..65538], .saturating));
        try equal(@as(u32, std.math.maxInt(u32)), z.sumTreeAs(u16, u32, buf[0..65538], .saturating));
        // u16 -> u64 across the same 65538-element multi-chunk flush must NOT clamp!
        const exp64: u64 = 65538 * @as(u64, 65535);
        try equal(exp64, z.sumOrderedAs(u16, u64, buf[0..65538], .saturating));
        try equal(exp64, z.sumTreeAs(u16, u64, buf[0..65538], .saturating));
    }

    // 4) u8 -> u32 / u64 across the 16 KiB VPMADDUBSW inner flush boundary (16384+ bytes)
    {
        const allocator = std.testing.allocator;
        const buf = try allocator.alloc(u8, 20000);
        defer allocator.free(buf);
        for (buf, 0..) |*slot, i| slot.* = @truncate((i * 131 + 17) & 0xFF);
        for ([_]usize{ 16383, 16384, 16385, 16511, 16512, 16513, 19999, 20000 }) |len| {
            try checkBoth(u8, u32, buf[0..len]);
            try checkBoth(u8, u64, buf[0..len]);
        }
    }
}

test "u64 saturating sums handle multi-wrap, cross-lane, and probe-boundary overflow edge cases" {
    const max64 = std.math.maxInt(u64);
    const msb: u64 = @as(u64, 1) << 63;
    const qtr: u64 = @as(u64, 1) << 62;
    var buf: [515]u64 align(64) = @splat(0);

    // 1) Wrap to exact 0 in lane 0 at index 0+16, followed by hundreds of zeros (overflow must stay latched!).
    @memset(&buf, 0);
    buf[0] = max64;
    buf[16] = 1;
    try equal(max64, z.sumOrderedAs(u64, u64, &buf, .saturating));
    try equal(max64, z.sumTreeAs(u64, u64, &buf, .saturating));

    // 2) Same lane wraps multiple times mod 2^64 (3 * max64 == max64 - 2 mod 2^64).
    @memset(&buf, 0);
    buf[0] = max64;
    buf[16] = max64;
    buf[32] = max64;
    try equal(max64, z.sumOrderedAs(u64, u64, &buf, .saturating));
    try equal(max64, z.sumTreeAs(u64, u64, &buf, .saturating));

    // 3) Cross-lane overflow: no single vector lane overflows, only horizontal sum overflows.
    @memset(&buf, 0);
    buf[0] = msb;
    buf[1] = msb - 1;
    try equal(max64, z.sumOrderedAs(u64, u64, &buf, .saturating));
    buf[1] = msb;
    try equal(max64, z.sumOrderedAs(u64, u64, &buf, .saturating));
    try equal(max64, z.sumTreeAs(u64, u64, &buf, .saturating));

    // 4) 4-way cross-lane exact boundary (4 * 2^62 == 2^64 -> saturates; 4*2^62 - 1 -> exact max64).
    @memset(&buf, 0);
    buf[0] = qtr;
    buf[1] = qtr;
    buf[2] = qtr;
    buf[3] = qtr - 1;
    try equal(max64, z.sumOrderedAs(u64, u64, &buf, .saturating));
    try equal(max64, z.sumTreeAs(u64, u64, &buf, .saturating));
    buf[3] = qtr;
    try equal(max64, z.sumOrderedAs(u64, u64, &buf, .saturating));
    try equal(max64, z.sumTreeAs(u64, u64, &buf, .saturating));

    // 5) Overflow ONLY in final masked tail (rem = 1, 2, 3).
    for ([_]usize{ 17, 18, 19, 129, 130, 131, 513, 514, 515 }) |len| {
        @memset(buf[0..len], 0);
        buf[0] = max64;
        buf[len - 1] = 1;
        try equal(max64, z.sumOrderedAs(u64, u64, buf[0..len], .saturating));
        try equal(max64, z.sumTreeAs(u64, u64, buf[0..len], .saturating));
    }

    // 6) Overflow ONLY across accumulators a0..a3 during final combine (lanes 0, 4, 8, 12).
    @memset(&buf, 0);
    buf[0] = qtr;
    buf[4] = qtr;
    buf[8] = qtr;
    buf[12] = qtr - 1;
    try equal(max64, z.sumOrderedAs(u64, u64, &buf, .saturating));
    buf[12] = qtr;
    try equal(max64, z.sumOrderedAs(u64, u64, &buf, .saturating));
    try equal(max64, z.sumTreeAs(u64, u64, &buf, .saturating));
}

test "all 10 unsigned saturating pairs remain comptime-evaluable and signed->unsigned stays exact" {
    comptime {
        @setEvalBranchQuota(500_000);
        for (unsigned_pairs) |pair| {
            const T = pair[0];
            const Acc = pair[1];
            for (.{ 0, 1, 2, 3, 4, 15, 16, 31, 32, 33 }) |len| {
                const ones = [_]T{1} ** len;
                const highs = [_]T{std.math.maxInt(T)} ** len;
                try checkBoth(T, Acc, &ones);
                try checkBoth(T, Acc, &highs);
            }
        }
    }
    // Valid nonnegative signed -> unsigned inputs still work identically on scalar @intCast path.
    const s8 = [_]i8{ 0, 1, 127, 50, 100, 127, 0, 3 };
    try equal(@as(u8, 255), z.sumOrderedAs(i8, u8, &s8, .saturating));
    try equal(@as(u8, 255), z.sumTreeAs(i8, u8, &s8, .saturating));
    try equal(@as(u32, 408), z.sumOrderedAs(i8, u32, &s8, .saturating));
    try equal(@as(u32, 408), z.sumTreeAs(i8, u32, &s8, .saturating));
    const s32 = [_]i32{ 1_000_000_000, 1_000_000_000, 1_000_000_000, 2_000_000_000 };
    try equal(@as(u32, std.math.maxInt(u32)), z.sumOrderedAs(i32, u32, &s32, .saturating));
    try equal(@as(u64, 5_000_000_000), z.sumOrderedAs(i32, u64, &s32, .saturating));
}
