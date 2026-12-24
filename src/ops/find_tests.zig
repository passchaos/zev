const std = @import("std");
const z = @import("../root.zig");

fn predGt42(comptime D: type, v: D.V) D.Mask {
    return D.gt(v, D.splat(42));
}

fn predEq77(comptime D: type, v: D.V) D.Mask {
    return D.eq(v, D.splat(77));
}

fn predAlwaysTrue(comptime D: type, _: D.V) D.Mask {
    return D.Mask.splat(true);
}

fn predAlwaysFalse(comptime D: type, _: D.V) D.Mask {
    return D.Mask.splat(false);
}

fn predIsNan(comptime D: type, v: D.V) D.Mask {
    return D.ne(v, v);
}

test "findFirst matches scalar oracle across all 10 element types, lengths, offsets, and positions" {
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64, f32, f64 }) |T| {
        const hit_val: T = 77;
        const miss_val: T = if (@typeInfo(T) == .float) 1.0 else 11;
        var storage: [320]T align(64) = @splat(miss_val);

        // Vary alignment offset (0..15 elements) and length (0..260 elements).
        const offsets = [_]usize{ 0, 1, 2, 3, 5, 7, 15 };
        for (offsets) |off| {
            const max_len: usize = 260;
            for (0..max_len + 1) |len| {
                const slice = storage[off..][0..len];
                @memset(slice, miss_val);

                // Miss
                try std.testing.expectEqual(@as(?usize, null), z.findFirst(T, slice, predEq77));
                try std.testing.expectEqual(@as(?usize, null), z.findFirst(T, slice, predGt42));
                try std.testing.expectEqual(@as(?usize, null), z.findFirst(T, slice, predAlwaysFalse));
                try std.testing.expectEqual(if (len == 0) @as(?usize, null) else @as(?usize, 0), z.findFirst(T, slice, predAlwaysTrue));

                if (len == 0) continue;

                // Single hit at every index for short/medium slices (off <= 3), or key indices otherwise.
                if (off <= 3 and len <= 135) {
                    for (0..len) |pos| {
                        slice[pos] = hit_val;
                        try std.testing.expectEqual(@as(?usize, pos), z.findFirst(T, slice, predEq77));
                        try std.testing.expectEqual(@as(?usize, pos), z.findFirst(T, slice, predGt42));
                        slice[pos] = miss_val;
                    }
                } else {
                    const positions = [_]usize{ 0, len / 4, len / 2, (3 * len) / 4, len - 1 };
                    for (positions) |pos| {
                        slice[pos] = hit_val;
                        try std.testing.expectEqual(@as(?usize, pos), z.findFirst(T, slice, predEq77));
                        slice[pos] = miss_val;
                    }
                }

                // Multiple hits must return the FIRST matching index.
                if (len >= 2) {
                    const p0 = len / 3;
                    const p1 = len - 1;
                    slice[p0] = hit_val;
                    slice[p1] = hit_val;
                    try std.testing.expectEqual(@as(?usize, p0), z.findFirst(T, slice, predEq77));
                    slice[p0] = miss_val;
                    slice[p1] = miss_val;
                }
            }
        }
    }
}

test "findFirst detects NaN and signed boundaries accurately" {
    inline for (.{ f32, f64 }) |T| {
        var buf: [131]T align(64) = @splat(0.0);
        for (0..buf.len) |len| {
            const slice = buf[0..len];
            try std.testing.expectEqual(@as(?usize, null), z.findFirst(T, slice, predIsNan));
            if (len > 0) {
                slice[len - 1] = std.math.nan(T);
                try std.testing.expectEqual(@as(?usize, len - 1), z.findFirst(T, slice, predIsNan));
                slice[len - 1] = -0.0;
                try std.testing.expectEqual(@as(?usize, null), z.findFirst(T, slice, predIsNan));
            }
        }
    }

    // Unsigned vs signed comparison boundary (128..255 vs -128..-1).
    const u8_data = [_]u8{ 0, 42, 43, 128, 255 };
    try std.testing.expectEqual(@as(?usize, 2), z.findFirst(u8, &u8_data, predGt42));
    const i8_data = [_]i8{ -128, -1, 0, 42, 43, 127 };
    try std.testing.expectEqual(@as(?usize, 4), z.findFirst(i8, &i8_data, predGt42));
}

test "findFirst preserves comptime evaluation across element types" {
    comptime {
        @setEvalBranchQuota(20_000);
        for (.{ u8, i8, u16, i16, u32, i32, u64, i64, f32, f64 }) |T| {
            const miss: T = 5;
            const hit: T = 77;
            const empty = [_]T{};
            if (z.findFirst(T, &empty, predEq77) != null) @compileError("comptime empty findFirst mismatch");
            const data = [_]T{ miss, miss, hit, miss, hit };
            if (z.findFirst(T, &data, predEq77) != 2) @compileError("comptime findFirst hit mismatch");
            const none = [_]T{ miss, miss, miss, miss };
            if (z.findFirst(T, &none, predEq77) != null) @compileError("comptime findFirst miss mismatch");
        }
    }
}
