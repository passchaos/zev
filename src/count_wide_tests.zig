const std = @import("std");
const z = @import("root.zig");

const equal = std.testing.expectEqual;

const WideTypes = .{ u16, i16, u32, i32, f32, u64, i64, f64 };

fn predEq42(comptime D: type, v: D.V) D.Mask {
    return D.eq(v, D.splat(42));
}

fn predGt42(comptime D: type, v: D.V) D.Mask {
    return D.gt(v, D.splat(42));
}

fn predLt42(comptime D: type, v: D.V) D.Mask {
    return D.lt(v, D.splat(42));
}

fn predNonzeroGt90(comptime D: type, v: D.V) D.Mask {
    if (D.eq(v, D.splat(0)).any()) @panic("countIf predicate received a zero element");
    return D.gt(v, D.splat(90));
}

fn patternValue(comptime T: type, idx: usize) T {
    const raw = [_]i32{ 1, 41, 42, 43, 90, 91, 127, 255, 500, 1024 };
    const v = raw[(idx * 7 + idx / 5) % raw.len];
    return switch (@typeInfo(T)) {
        .float => @floatFromInt(if (idx % 11 == 0) -v else v),
        .int => |info| if (info.signedness == .signed)
            @intCast(if (idx % 11 == 0) -v else v)
        else
            @intCast(v),
        else => unreachable,
    };
}

fn scalarCount(comptime T: type, src: []const T, comptime op: enum { eq, gt, lt, gt90 }) usize {
    var total: usize = 0;
    for (src) |v| {
        const hit = switch (op) {
            .eq => v == @as(T, 42),
            .gt => v > @as(T, 42),
            .lt => v < @as(T, 42),
            .gt90 => v > @as(T, 90),
        };
        total += @intFromBool(hit);
    }
    return total;
}

test "wide countIf matches scalar oracle across all 8 types, offsets, and lengths" {
    inline for (WideTypes) |T| {
        var buf: [600]T align(64) = @splat(0);
        const max_off = 32 / @sizeOf(T);
        for (0..max_off) |off| {
            @memset(&buf, 0);
            const live = buf[off..][0..520];
            for (live, 0..) |*slot, i| slot.* = patternValue(T, i + off);

            // Exhaustive lengths 0..136 cover short, 1..4 vec, 5..8 vec, and loop entry.
            for (0..137) |len| {
                const src = live[0..len];
                try equal(scalarCount(T, src, .eq), z.countIf(T, src, predEq42));
                try equal(scalarCount(T, src, .gt), z.countIf(T, src, predGt42));
                try equal(scalarCount(T, src, .lt), z.countIf(T, src, predLt42));
                try equal(scalarCount(T, src, .gt90), z.countIf(T, src, predNonzeroGt90));
            }
            // Key alignment-prologue & multi-batch boundary lengths.
            const extra_lens = [_]usize{ 191, 192, 193, 255, 256, 257, 383, 384, 385, 511, 512, 513, 519, 520 };
            for (extra_lens) |len| {
                const src = live[0..len];
                try equal(scalarCount(T, src, .eq), z.countIf(T, src, predEq42));
                try equal(scalarCount(T, src, .gt), z.countIf(T, src, predGt42));
                try equal(scalarCount(T, src, .lt), z.countIf(T, src, predLt42));
                try equal(scalarCount(T, src, .gt90), z.countIf(T, src, predNonzeroGt90));
            }
        }
    }
}

test "wide countIf preserves exact single-hit lane positions for all 8 types" {
    inline for (WideTypes) |T| {
        var buf: [160]T align(64) = @splat(0);
        const hit: T = 97;
        const miss: T = 17;
        const lengths = [_]usize{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 15, 16, 17, 24, 31, 32, 33, 63, 64, 65, 127, 128, 129 };
        for ([_]usize{ 0, 1 }) |off| {
            for (lengths) |len| {
                @memset(&buf, 0);
                const src = buf[off..][0..len];
                @memset(src, miss);
                try equal(@as(usize, 0), z.countIf(T, src, predNonzeroGt90));
                for (src) |*slot| {
                    slot.* = hit;
                    try equal(@as(usize, 1), z.countIf(T, src, predNonzeroGt90));
                    slot.* = miss;
                }
            }
        }
    }
}

test "wide countIf handles signed, unsigned wraparound, and IEEE-754 edge values" {
    inline for (.{ u16, u32, u64 }) |T| {
        const msb: T = @as(T, 1) << (@bitSizeOf(T) - 1);
        const max: T = std.math.maxInt(T);
        const vals = [_]T{ 0, 1, 41, 42, 43, msb - 1, msb, msb + 1, max - 1, max };
        var data: [140]T = undefined;
        for (&data, 0..) |*slot, i| slot.* = vals[i % vals.len];
        for ([_]usize{ 1, 3, 7, 8, 16, 32, 64, 128, 140 }) |len| {
            try equal(scalarCount(T, data[0..len], .eq), z.countIf(T, data[0..len], predEq42));
            try equal(scalarCount(T, data[0..len], .gt), z.countIf(T, data[0..len], predGt42));
            try equal(scalarCount(T, data[0..len], .lt), z.countIf(T, data[0..len], predLt42));
        }
    }
    inline for (.{ i16, i32, i64 }) |T| {
        const min = std.math.minInt(T);
        const max = std.math.maxInt(T);
        const vals = [_]T{ min, min + 1, -42, -1, 0, 1, 41, 42, 43, max - 1, max };
        var data: [140]T = undefined;
        for (&data, 0..) |*slot, i| slot.* = vals[i % vals.len];
        for ([_]usize{ 1, 3, 7, 8, 16, 32, 64, 128, 140 }) |len| {
            try equal(scalarCount(T, data[0..len], .eq), z.countIf(T, data[0..len], predEq42));
            try equal(scalarCount(T, data[0..len], .gt), z.countIf(T, data[0..len], predGt42));
            try equal(scalarCount(T, data[0..len], .lt), z.countIf(T, data[0..len], predLt42));
        }
    }
    inline for (.{ f32, f64 }) |T| {
        const vals = [_]T{
            std.math.nan(T),
            -std.math.inf(T),
            -42.0,
            -0.0,
            0.0,
            41.5,
            42.0,
            42.5,
            std.math.inf(T),
            std.math.floatTrueMin(T),
        };
        var data: [140]T = undefined;
        for (&data, 0..) |*slot, i| slot.* = vals[i % vals.len];
        for ([_]usize{ 1, 3, 7, 8, 16, 32, 64, 128, 140 }) |len| {
            try equal(scalarCount(T, data[0..len], .eq), z.countIf(T, data[0..len], predEq42));
            try equal(scalarCount(T, data[0..len], .gt), z.countIf(T, data[0..len], predGt42));
            try equal(scalarCount(T, data[0..len], .lt), z.countIf(T, data[0..len], predLt42));
        }
    }
}

test "wide countIf evaluates cleanly at comptime across all 8 types" {
    inline for (WideTypes) |T| {
        const sample = [_]T{ 1, 42, 91, 42, 100, 7, 42, 95, 13 };
        const c_eq = comptime z.countIf(T, &sample, predEq42);
        const c_gt = comptime z.countIf(T, &sample, predGt42);
        const c_lt = comptime z.countIf(T, &sample, predLt42);
        try equal(@as(usize, 3), c_eq);
        try equal(@as(usize, 3), c_gt);
        try equal(@as(usize, 3), c_lt);
    }
    inline for (.{ f32, f64 }) |T| {
        const nan_sample = [_]T{ std.math.nan(T), 42.0, -0.0, 99.0, -std.math.inf(T) };
        const c_eq = comptime z.countIf(T, &nan_sample, predEq42);
        const c_gt = comptime z.countIf(T, &nan_sample, predGt42);
        const c_lt = comptime z.countIf(T, &nan_sample, predLt42);
        try equal(@as(usize, 1), c_eq);
        try equal(@as(usize, 1), c_gt);
        try equal(@as(usize, 2), c_lt);
    }
}

test "wide countIf u16 and i16 never overflow across >65536 and multi-chunk flush boundaries" {
    const allocator = std.testing.allocator;
    // 524,160 = 8190 * 64 is the AVX2 16-bit single-pass flush boundary; test >2x to force multiple flushes.
    const max_len: usize = 1_100_037;
    const lengths = [_]usize{
        65_535,
        65_536,
        65_537,
        262_144,
        262_145,
        524_159,
        524_160,
        524_161,
        524_175,
        524_176,
        524_177,
        1_048_319,
        1_048_320,
        1_048_321,
        max_len,
    };

    inline for (.{ u16, i16 }) |T| {
        const buf = try allocator.alloc(T, max_len + 16);
        defer allocator.free(buf);
        const hit: T = 123;
        const miss: T = 17;

        for ([_]usize{ 0, 1, 15 }) |off| {
            @memset(buf, 0);
            const live = buf[off..][0..max_len];

            // 100% matching exercises worst-case per-lane accumulator saturation & flush.
            @memset(live, hit);
            for (lengths) |len| {
                try equal(len, z.countIf(T, live[0..len], predNonzeroGt90));
            }

            // 0% matching + single hit at the final element after multiple flushes.
            @memset(live, miss);
            for ([_]usize{ 65_537, 524_161, 1_048_321, max_len }) |len| {
                live[len - 1] = hit;
                try equal(@as(usize, 1), z.countIf(T, live[0..len], predNonzeroGt90));
                live[0] = hit;
                try equal(@as(usize, 2), z.countIf(T, live[0..len], predNonzeroGt90));
                live[0] = miss;
                live[len - 1] = miss;
            }

            // Mixed non-uniform pattern across flush boundaries.
            var expected_at: usize = 0;
            var next_idx: usize = 0;
            for (live, 0..) |*slot, i| {
                const is_hit = (i % 3 == 0) or (i % 17 == 1);
                slot.* = if (is_hit) hit else miss;
                expected_at += @intFromBool(is_hit);
                if (next_idx < lengths.len and i + 1 == lengths[next_idx]) {
                    try equal(expected_at, z.countIf(T, live[0 .. i + 1], predNonzeroGt90));
                    next_idx += 1;
                }
            }
        }
    }
}

test "wide countIf 32-bit and 64-bit preserve exact counts at >65536 elements" {
    const allocator = std.testing.allocator;
    const len: usize = 65_537;
    inline for (.{ u32, i32, f32, u64, i64, f64 }) |T| {
        const buf = try allocator.alloc(T, len + 8);
        defer allocator.free(buf);
        const hit: T = 123;
        const miss: T = 17;
        for ([_]usize{ 0, 1 }) |off| {
            @memset(buf, 0);
            const src = buf[off..][0..len];
            @memset(src, hit);
            try equal(len, z.countIf(T, src, predNonzeroGt90));
            var expected: usize = 0;
            for (src, 0..) |*slot, i| {
                const is_hit = (i * 5 + i / 13) % 4 == 0;
                slot.* = if (is_hit) hit else miss;
                expected += @intFromBool(is_hit);
            }
            try equal(expected, z.countIf(T, src, predNonzeroGt90));
        }
    }
}
