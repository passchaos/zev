const std = @import("std");
const z = @import("root.zig");
const equal = std.testing.expectEqual;

const max_length = 4097;
const long_lengths = [_]usize{
    255,  256,  257,  511,  512,  513,  1023, 1024, 1025,
    2047, 2048, 2049, 4095, 4096, 4097,
};

// Deliberately use rounds and scratch, not the implementation's recursive split.
fn referenceInt(comptime T: type, comptime Acc: type, values: []const T, comptime overflow: z.Overflow) Acc {
    var scratch: [max_length]Acc = undefined;
    for (values, 0..) |value, i| scratch[i] = @intCast(value);
    if (values.len == 0) return 0;
    var len = values.len;
    while (len > 1) {
        var read: usize = 0;
        var write: usize = 0;
        while (read + 1 < len) : (read += 2) {
            const a = scratch[read];
            const b = scratch[read + 1];
            scratch[write] = switch (overflow) {
                .checked => a + b,
                .wrapping => a +% b,
                .saturating => a +| b,
            };
            write += 1;
        }
        if (read != len) {
            scratch[write] = scratch[read];
            write += 1;
        }
        len = write;
    }
    return scratch[0];
}

fn checkInt(comptime T: type, comptime Acc: type, values: []const T, comptime overflow: z.Overflow) !void {
    const expected = referenceInt(T, Acc, values, overflow);
    const actual = z.sumTreeAs(T, Acc, values, overflow);
    if (expected != actual) std.debug.print("tree sums {s}->{s} {s} length={d}\n", .{
        @typeName(T), @typeName(Acc), @tagName(overflow), values.len,
    });
    try equal(expected, actual);
    // Modular addition and unsigned saturation are associative, so both APIs
    // must match the independent scratch oracle even with shared optimizations.
    if (overflow == .wrapping or (overflow == .saturating and @typeInfo(Acc).int.signedness == .unsigned))
        try equal(expected, z.sumOrderedAs(T, Acc, values, overflow));
}

fn checkIntLength(comptime T: type, values: []const T, checked_values: []const T) !void {
    const Wide = @Int(@typeInfo(T).int.signedness, 128);
    // Checked arithmetic is only exercised where every intermediate fits.
    try checkInt(T, T, checked_values, .checked);
    inline for (.{ z.Overflow.checked, .wrapping, .saturating }) |overflow| {
        // Widen before adding, including sign extension of negative inputs.
        try checkInt(T, Wide, values, overflow);
    }
    try checkInt(T, T, values, .wrapping);
    try checkInt(T, T, values, .saturating);
}

test "integer tree sums cover all short lengths and longer power boundaries" {
    inline for (.{ i8, u8, i16, u16, i32, u32, i64, u64 }) |T| {
        var values: [max_length]T = undefined;
        var checked_values: [max_length]T = undefined;
        const hi = std.math.maxInt(T);
        const lo = std.math.minInt(T);
        for (&values, &checked_values, 0..) |*value, *checked, i| {
            if (@typeInfo(T).int.signedness == .signed) {
                const pattern = [_]T{ hi, hi, lo, lo, 17, -19, hi, -hi, -1, 0, 3, lo, hi };
                value.* = pattern[i % pattern.len];
                checked.* = if (i % 2 == 0) hi else -hi;
            } else {
                const pattern = [_]T{ hi, hi, 1, 0, hi - 1, 17, 3, hi, 0, 1, 29 };
                value.* = pattern[i % pattern.len];
                checked.* = if (i == 0) hi else 0;
            }
        }
        for (0..130) |len| try checkIntLength(T, values[0..len], checked_values[0..len]);
        for (long_lengths) |len| try checkIntLength(T, values[0..len], checked_values[0..len]);
    }
}

test "signed integer fixed leaves preserve each adjacent saturation and checked pair" {
    inline for (.{ i8, i16, i32, i64 }) |T| {
        const hi = std.math.maxInt(T);
        const lo = std.math.minInt(T);
        var values: [8]T = undefined;
        // Exhaust every four-item combination of both extrema, zero and +/-1.
        const choices = [_]T{ lo, hi, -1, 0, 1 };
        for (0..625) |encoding| {
            var code = encoding;
            for (values[0..4]) |*value| {
                value.* = choices[code % choices.len];
                code /= choices.len;
            }
            try checkInt(T, T, values[0..4], .saturating);
        }
        // Every eight-item extrema/zero combination stresses both levels of
        // the fixed leaf, including saturation inside either four-item half.
        const extremes = [_]T{ lo, hi, 0 };
        for (0..6561) |encoding| {
            var code = encoding;
            for (&values) |*value| {
                value.* = extremes[code % extremes.len];
                code /= extremes.len;
            }
            try checkInt(T, T, &values, .saturating);
        }
        // Both trees are checked-valid, but a linear fold overflows at index 2.
        const checked = [_]T{ hi, 0, 1, -1, -hi, 0, -1, 1 };
        try equal(hi, z.sumTreeAs(T, T, checked[0..4], .checked));
        try equal(@as(T, 0), z.sumTreeAs(T, T, &checked, .checked));
        comptime {
            try checkInt(T, T, &.{ hi, hi, lo, lo }, .saturating);
            try checkInt(T, T, &.{ hi, hi, lo, lo, hi, lo, 1, -1 }, .saturating);
            try equal(@as(T, 0), z.sumTreeAs(T, T, &checked, .checked));
        }
    }
    // The fixed leaves still cast each wider input before doing arithmetic.
    try checkInt(i16, i8, &.{ 127, 127, -128, -128 }, .saturating);
    try checkInt(i16, i8, &.{ 127, 127, -128, -128, 127, -128, 1, -1 }, .saturating);
    try equal(@as(i8, 0), z.sumTreeAs(i16, i8, &.{ 127, 0, 1, -1, -127, 0, -1, 1 }, .checked));
}

fn fillWrapping(comptime T: type, values: []T, pattern_index: usize) void {
    const Bits = @Int(.unsigned, @bitSizeOf(T));
    for (values, 0..) |*value, i| {
        value.* = switch (pattern_index) {
            // Mix all bits, including the high half of 64-bit lanes, rather
            // than testing only small integers sign-extended into wide lanes.
            0 => @bitCast(@as(Bits, @truncate((@as(u64, @intCast(i)) *% 0x9e3779b97f4a7c15) ^ 0xd1b54a32d192ed03))),
            1 => if (i % 2 == 0) std.math.minInt(T) else std.math.maxInt(T),
            else => std.math.maxInt(T),
        };
    }
}

test "wrapping sums agree for same-type integers at vector and power boundaries" {
    inline for (.{ i8, u8, i16, u16, i32, u32, i64, u64 }) |T| {
        var values: [max_length + 7]T align(64) = undefined;
        for (0..3) |pattern| {
            fillWrapping(T, &values, pattern);
            for (0..8) |offset| {
                // Covers every tail around native 2N/4N accumulator thresholds,
                // including 256-byte groups, without assuming a host lane count.
                for (0..258) |len| try checkInt(T, T, values[offset..][0..len], .wrapping);
                for (long_lengths) |len| try checkInt(T, T, values[offset..][0..len], .wrapping);
            }
        }
    }
}

test "unsigned saturating sums preserve every lane and global saturation thresholds" {
    inline for (.{ u8, u16 }) |T| {
        var values: [max_length + 7]T align(64) = undefined;
        const hi = std.math.maxInt(T);
        for (0..8) |offset| {
            for (0..258 + long_lengths.len) |index| {
                const len = if (index < 258) index else long_lengths[index - 258];
                const src = values[offset..][0..len];
                // Multiple contributions without saturation: at most 129 ones.
                for (src, 0..) |*value, i| value.* = @intFromBool(i % 32 == 0);
                try checkInt(T, T, src, .saturating);
                if (len < 2) continue;
                // Separated lanes sum to max-1, then exactly max+1. Neither
                // input alone saturates, including at long vector boundaries.
                @memset(src, 0);
                src[len / 4] = hi / 2;
                src[len - 1] = hi / 2;
                try checkInt(T, T, src, .saturating);
                src[len - 1] += 2;
                try checkInt(T, T, src, .saturating);
            }
            // Scan both halves of every likely vector and the scalar tail;
            // saturated dense inputs alone could hide dropped upper lanes.
            const src = values[offset..][0..130];
            @memset(src, 0);
            for (0..src.len) |lane| {
                src[lane] = hi - 1;
                try checkInt(T, T, src, .saturating);
                src[lane] = 0;
            }
        }
    }
}

test "unsigned saturating sums retain every short lane" {
    inline for (.{ u8, u16 }) |T| {
        const N = z.Block(T, .native).N;
        const hi = std.math.maxInt(T);
        var values: [2 * N]T align(64) = undefined;
        // Cover every element alignment of the largest short block. Single
        // nonzero lanes prevent saturation from hiding a dropped contribution.
        for (0..@max(1, N / 2)) |offset| {
            for (0..N) |len| {
                const src = values[offset..][0..len];
                @memset(src, 0);
                for (0..len) |lane| {
                    src[lane] = hi - 1;
                    try checkInt(T, T, src, .saturating);
                    src[lane] = 0;
                }
                @memset(src, 1);
                try checkInt(T, T, src, .saturating);
                if (len < 2) continue;
                @memset(src, 0);
                src[0] = hi / 2;
                src[len - 1] = hi / 2;
                for (0..3) |_| {
                    try checkInt(T, T, src, .saturating);
                    src[len - 1] += 1;
                }
            }
        }
    }
}

test "unsigned saturating sums remain comptime across native thresholds" {
    comptime {
        @setEvalBranchQuota(500_000);
        for (.{ u8, u16 }) |T| {
            const N = z.Block(T, .native).N;
            for (.{ 0, 1, 2, 3, 4, N - 1, N, N + 1, 2 * N + 1 }) |len| {
                const low = [_]T{1} ** len;
                const high = [_]T{std.math.maxInt(T)} ** len;
                try checkInt(T, T, &low, .saturating);
                try checkInt(T, T, &high, .saturating);
            }
        }
    }
}

fn checkNarrowSums() !void {
    // Every input fits i8; only accumulation may overflow. Wrapping must not
    // silently turn the preceding per-element conversion into truncation.
    try equal(@as(i8, -1), z.sumTreeAs(i16, i8, &.{ 120, 120, -120, -120 }, .saturating));
    try equal(@as(i8, 0), z.sumTreeAs(i16, i8, &.{ 120, 120, -120, -120 }, .wrapping));
    try equal(@as(i8, -16), z.sumTreeAs(u16, i8, &.{ 120, 120 }, .wrapping));
    try equal(@as(u8, 255), z.sumTreeAs(i16, u8, &.{ 100, 100, 55 }, .checked));
    // A linear checked fold would overflow at its third element; this tree is
    // valid: (127 + 0) + (1 - 1). Keep checked distinct from the wrapping fold.
    try equal(@as(i8, 127), z.sumTreeAs(i16, i8, &.{ 127, 0, 1, -1 }, .checked));
    inline for (.{ i16, u16 }) |T| {
        // Unsigned Acc saturation is associative even for signed or wider
        // inputs, but every input must still convert exactly before adding.
        try equal(@as(u8, 0), z.sumTreeAs(T, u8, &.{}, .saturating));
        try equal(@as(u8, 0), z.sumTreeAs(T, u8, &.{0}, .saturating));
        try equal(@as(u8, 37), z.sumTreeAs(T, u8, &.{37}, .saturating));
        try equal(@as(u8, 255), z.sumTreeAs(T, u8, &.{255}, .saturating));
        try equal(@as(u8, 254), z.sumTreeAs(T, u8, &.{ 100, 100, 54 }, .saturating));
        try equal(@as(u8, 255), z.sumTreeAs(T, u8, &.{ 255, 0, 1 }, .saturating));
        try equal(@as(u8, 255), z.sumTreeAs(T, u8, &.{ 200, 100, 0, 1, 0 }, .saturating));
        try checkInt(T, u8, &.{ 100, 100, 55, 0, 1, 0, 255, 0, 1 }, .saturating);
    }
    // Acc is any integer type, not just a standard SIMD element width.
    try equal(@as(u0, 0), z.sumTreeAs(u8, u0, &.{ 0, 0, 0, 0, 0 }, .saturating));
    try equal(@as(u1, 1), z.sumTreeAs(i8, u1, &.{ 0, 1, 0, 1, 0 }, .saturating));
    inline for (.{ z.Overflow.checked, .wrapping, .saturating }) |overflow| {
        try checkInt(i16, i8, &.{ 45, -40 }, overflow);
        try checkInt(i16, i8, &.{ 45, -40, 10 }, overflow);
    }
}

test "integer tree sums preserve nonassociative saturation and unsigned wrapping" {
    try checkNarrowSums();
    const signed = [_]i8{ 120, 120, -120, -120 };
    try equal(@as(i8, -1), z.sumTreeAs(i8, i8, &signed, .saturating));
    try equal(@as(i8, -113), z.sumOrderedAs(i8, i8, &signed, .saturating));
    try equal(@as(i8, -128), z.sumTreeAs(i8, i8, &.{ -120, -120 }, .saturating));
    try equal(@as(i8, 127), z.sumTreeAs(i8, i8, &.{ 120, 120 }, .saturating));
    try equal(@as(u8, 88), z.sumTreeAs(u8, u8, &.{ 200, 200, 200 }, .wrapping));
    try equal(@as(u8, 255), z.sumTreeAs(u8, u8, &.{ 200, 200, 200 }, .saturating));
    try equal(@as(u16, 600), z.sumTreeAs(u8, u16, &.{ 200, 200, 200 }, .checked));
    inline for (.{ z.Overflow.checked, .wrapping, .saturating }) |overflow| {
        try equal(@as(i16, -257), z.sumTreeAs(i8, i16, &.{ -128, -128, -1 }, overflow));
        try equal(@as(i16, 0), z.sumTreeAs(i8, i16, &.{}, overflow));
        try equal(@as(i16, -128), z.sumTreeAs(i8, i16, &.{-128}, overflow));
    }
}

fn referenceFloat(comptime T: type, values: []const T) T {
    @setFloatMode(.strict);
    var scratch: [max_length]T = undefined;
    @memcpy(scratch[0..values.len], values);
    if (values.len == 0) return 0;
    var len = values.len;
    while (len > 1) {
        var read: usize = 0;
        var write: usize = 0;
        while (read + 1 < len) : (read += 2) {
            scratch[write] = scratch[read] + scratch[read + 1];
            write += 1;
        }
        if (read != len) {
            scratch[write] = scratch[read];
            write += 1;
        }
        len = write;
    }
    return scratch[0];
}

fn checkFloat(comptime T: type, values: []const T) !void {
    const expected_value = referenceFloat(T, values);
    const actual_value = z.sumTree(T, values);
    // NaN sign/payload may differ between scalar and SIMD additions. Infinities
    // must retain their sign; finite values (including both zeros) match bits.
    if (std.math.isNan(expected_value)) {
        try std.testing.expect(std.math.isNan(actual_value));
        return;
    }
    if (std.math.isInf(expected_value)) {
        try equal(expected_value, actual_value);
        return;
    }
    const Bits = @Int(.unsigned, @bitSizeOf(T));
    const expected: Bits = @bitCast(expected_value);
    const actual: Bits = @bitCast(actual_value);
    if (expected != actual) std.debug.print("tree sums {s} length={d} expected=0x{x} found=0x{x}\n", .{
        @typeName(T), values.len, expected, actual,
    });
    try equal(expected, actual);
}

fn fillFloats(comptime T: type, values: []T, pattern_index: usize) void {
    const Bits = @Int(.unsigned, @bitSizeOf(T));
    const tiny: T = @bitCast(@as(Bits, 1));
    const huge: T = if (T == f32) 0x1p24 else 0x1p53;
    for (values, 0..) |*value, i| {
        value.* = switch (pattern_index) {
            0 => blk: {
                const pattern = [_]T{ huge, 1, -huge, 3, -0.5, huge, -2, -huge, 0.25, 7, -3 };
                break :blk pattern[i % pattern.len];
            },
            1 => blk: {
                const pattern = [_]T{ tiny, tiny, -tiny, 0.0, -0.0, tiny, -tiny };
                break :blk pattern[i % pattern.len];
            },
            else => -0.0,
        };
    }
}

test "floating tree sums match strict bits at longer power boundaries" {
    inline for (.{ f32, f64 }) |T| {
        // A known vector-aligned base makes offsets 1..7 exercise addresses
        // that retain T alignment without requiring 4/8-lane vector alignment.
        var values: [max_length + 7]T align(64) = undefined;
        for (0..3) |pattern| {
            fillFloats(T, &values, pattern);
            for (0..8) |offset| {
                for (0..130) |len| try checkFloat(T, values[offset..][0..len]);
                for (long_lengths) |len| try checkFloat(T, values[offset..][0..len]);
            }
        }
        try checkFloat(T, &.{ std.math.inf(T), -std.math.inf(T) });
        try checkFloat(T, &.{ 1, std.math.nan(T), 2 });
        try checkFloat(T, &.{ std.math.inf(T), 1, -2 });
        try checkFloat(T, &.{ -std.math.inf(T), 1, -2 });
        // Put each exceptional value in every leaf lane. Opposite infinities
        // also meet at every possible round, not just in one adjacent pair.
        for ([_]usize{ 4, 8 }) |len| {
            for (0..8) |offset| {
                const leaf = values[offset..][0..len];
                for (0..len) |lane| {
                    for ([_]T{ std.math.nan(T), std.math.inf(T), -std.math.inf(T) }) |special| {
                        fillFloats(T, leaf, 0);
                        leaf[lane] = special;
                        try checkFloat(T, leaf);
                    }
                    for (0..len) |other| {
                        if (other == lane) continue;
                        fillFloats(T, leaf, 0);
                        leaf[lane] = std.math.inf(T);
                        leaf[other] = -std.math.inf(T);
                        try checkFloat(T, leaf);
                    }
                }
            }
        }
    }
}

fn checkComptimeSums() !void {
    @setEvalBranchQuota(500_000);
    try checkNarrowSums();
    inline for (.{ i8, u8, i16, u16, i32, u32, i64, u64 }) |T| {
        var values: [17]T = undefined;
        for (0..3) |pattern| {
            fillWrapping(T, &values, pattern);
            for ([_]usize{ 0, 1, 2, 7, 8, 9, 16, 17 }) |len|
                try checkInt(T, T, values[0..len], .wrapping);
        }
    }
    inline for (.{ f32, f64 }) |T| {
        var values: [1025]T = undefined;
        for (0..3) |pattern| {
            fillFloats(T, &values, pattern);
            for ([_]usize{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 127, 128, 129, 255, 256, 257, 1023, 1024, 1025 }) |len|
                try checkFloat(T, values[0..len]);
        }
    }
    inline for (.{ z.Overflow.checked, .wrapping, .saturating }) |overflow| {
        try checkInt(i8, i16, &.{}, overflow);
        try checkInt(i8, i16, &.{-128}, overflow);
        try checkInt(i8, i16, &.{ -128, -128, 127, -1, 17 }, overflow);
    }
    try checkInt(i8, i8, &.{ 120, 120, -120, -120, 7 }, .saturating);
    try checkInt(u8, u8, &.{ 255, 255, 1, 200, 17 }, .wrapping);
    try checkInt(u8, u8, &.{ 255, 255, 1, 200, 17 }, .saturating);
}

test "tree sums support comptime integer modes and strict floating rounds" {
    try comptime checkComptimeSums();
}
