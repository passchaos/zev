const std = @import("std");
const z = @import("root.zig");

const expect = std.testing.expect;
const equal = std.testing.expectEqual;

const WideTypes = .{ u16, i16, u32, i32, f32, u64, i64, f64 };

fn thresholdOf(comptime T: type) T {
    return switch (T) {
        u16 => 500,
        i16 => 0,
        u32 => 500,
        i32 => 0,
        f32 => 0.0,
        u64 => 500,
        i64 => 0,
        f64 => 0.0,
        else => unreachable,
    };
}

fn predGt(comptime T: type) type {
    const t = thresholdOf(T);
    return struct {
        fn call(comptime D: type, v: D.V) D.Mask {
            return D.gt(v, D.splat(t));
        }
    };
}

fn makeVal(comptime T: type, keep: bool, idx: usize) T {
    return switch (T) {
        u16 => if (keep) @as(u16, 501 + @as(u16, @intCast(idx % 60000))) else @as(u16, @intCast(idx % 501)),
        i16 => if (keep) @as(i16, 1 + @as(i16, @intCast(idx % 30000))) else -@as(i16, @intCast(idx % 30000)),
        u32 => if (keep) @as(u32, 501 + @as(u32, @intCast(idx))) else @as(u32, @intCast(idx % 501)),
        i32 => if (keep) @as(i32, 1 + @as(i32, @intCast(idx))) else -@as(i32, @intCast(idx)),
        f32 => if (keep) @as(f32, @floatFromInt(1 + (idx % 10000))) else -@as(f32, @floatFromInt(idx % 10000)),
        u64 => if (keep) @as(u64, 501 + @as(u64, @intCast(idx))) else @as(u64, @intCast(idx % 501)),
        i64 => if (keep) @as(i64, 1 + @as(i64, @intCast(idx))) else -@as(i64, @intCast(idx)),
        f64 => if (keep) @as(f64, @floatFromInt(1 + (idx % 100000))) else -@as(f64, @floatFromInt(idx % 100000)),
        else => unreachable,
    };
}

fn sentinelOf(comptime T: type) T {
    const U = @Int(.unsigned, @bitSizeOf(T));
    return @bitCast(@as(U, std.math.maxInt(U) / 255 * 0xa5));
}

fn bitEq(comptime T: type, a: T, b: T) bool {
    const U = @Int(.unsigned, @bitSizeOf(T));
    return @as(U, @bitCast(a)) == @as(U, @bitCast(b));
}

fn refFilter(comptime T: type, src: []const T, dst: []T) z.FilterResult {
    const t = thresholdOf(T);
    var written: usize = 0;
    for (src, 0..) |v, i| {
        if (v > t) {
            if (written == dst.len) return .{ .consumed = i, .written = written };
            dst[written] = v;
            written += 1;
        }
    }
    return .{ .consumed = src.len, .written = written };
}

fn verifyExact(comptime T: type, src: []const T, cap: usize, scratch_ref: []T, scratch_got: []T) !void {
    const sent = sentinelOf(T);
    const guard: usize = 16;
    const total = guard + cap + guard;
    @memset(scratch_got[0..total], sent);
    const ref = refFilter(T, src, scratch_ref[0..cap]);
    const got = z.filterInto(T, src, scratch_got[guard..][0..cap], predGt(T).call);
    try equal(ref, got);
    for (scratch_ref[0..ref.written], scratch_got[guard..][0..got.written]) |e, g| {
        try expect(bitEq(T, e, g));
    }
    // Strict exact-prefix contract: no byte before dst or past dst[0..written] may change.
    for (scratch_got[0..guard]) |v| try expect(bitEq(T, v, sent));
    for (scratch_got[guard + got.written .. total]) |v| try expect(bitEq(T, v, sent));
}

test "wide filterInto matches scalar reference for all short lengths and capacities" {
    inline for (WideTypes) |T| {
        var src_buf: [80]T = undefined;
        var ref_buf: [160]T = undefined;
        var got_buf: [160]T = undefined;

        var rng = std.Random.DefaultPrng.init(0xC0FFEE +% @bitSizeOf(T));
        const r = rng.random();

        // Exhaustive short lengths 0..68 across mixed, all-kept, all-dropped, and single-hit patterns.
        for (0..69) |len| {
            for (src_buf[0..len], 0..) |*p, i| p.* = makeVal(T, r.boolean(), i);
            const caps = [_]usize{ 0, 1, 2, 3, 4, 7, 8, 15, 16, 31, 32, len, len + 17 };
            for (caps) |cap| {
                try verifyExact(T, src_buf[0..len], cap, &ref_buf, &got_buf);
            }
            // All-kept and all-dropped
            for (src_buf[0..len], 0..) |*p, i| p.* = makeVal(T, true, i);
            for ([_]usize{ 0, 1, @min(len, 3), len / 2, len, len + 19 }) |cap| {
                try verifyExact(T, src_buf[0..len], cap, &ref_buf, &got_buf);
            }
            for (src_buf[0..len], 0..) |*p, i| p.* = makeVal(T, false, i);
            for ([_]usize{ 0, 1, len, len + 19 }) |cap| {
                try verifyExact(T, src_buf[0..len], cap, &ref_buf, &got_buf);
            }
        }

        // Single-hit at every lane for lengths up to 35 (catches off-by-one masks/tails).
        for ([_]usize{ 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 31, 32, 33, 35 }) |len| {
            for (0..len) |hit_pos| {
                for (src_buf[0..len], 0..) |*p, i| p.* = makeVal(T, i == hit_pos, i);
                for ([_]usize{ 0, 1, 2, len + 8 }) |cap| {
                    try verifyExact(T, src_buf[0..len], cap, &ref_buf, &got_buf);
                }
            }
        }
    }
}

test "wide filterInto covers bulk batching, density transitions, sparse staging, and partial stops" {
    const alloc = std.testing.allocator;
    inline for (WideTypes) |T| {
        const lengths = [_]usize{ 64, 65, 96, 127, 128, 129, 191, 192, 193, 255, 256, 257, 513, 1024, 1025, 2051 };
        const max_len: usize = 2051;
        const src_buf = try alloc.alloc(T, max_len);
        defer alloc.free(src_buf);
        const ref_buf = try alloc.alloc(T, max_len + 64);
        defer alloc.free(ref_buf);
        const got_buf = try alloc.alloc(T, max_len + 96);
        defer alloc.free(got_buf);

        var rng = std.Random.DefaultPrng.init(0xBEEF00 +% @sizeOf(T) * 17);
        const r = rng.random();

        for (lengths) |len| {
            const src = src_buf[0..len];
            // Pattern 0: 0%, 1: 5%, 2: 50%, 3: 95%, 4: 100%, 5: dense->zero->dense->sparse->100%
            for (0..6) |pat| {
                for (src, 0..) |*p, i| {
                    const keep = switch (pat) {
                        0 => false,
                        1 => r.uintLessThan(u32, 100) < 5,
                        2 => r.uintLessThan(u32, 100) < 50,
                        3 => r.uintLessThan(u32, 100) < 95,
                        4 => true,
                        5 => switch ((i / 64) % 5) {
                            0 => (i & 1) == 0,
                            1 => false,
                            2 => true,
                            3 => (i % 29) == 0,
                            else => (i % 3) != 0,
                        },
                        else => unreachable,
                    };
                    p.* = makeVal(T, keep, i);
                }
                const caps = [_]usize{ 0, 1, 3, 7, 8, 15, 16, 31, 32, 63, 64, 65, 127, 128, 129, len / 2, len, len + 37 };
                for (caps) |cap| {
                    if (cap > max_len + 48) continue;
                    try verifyExact(T, src, cap, ref_buf, got_buf);
                }
            }
        }
    }
}

test "wide filterInto resumable chunks consume every matching element exactly once" {
    const alloc = std.testing.allocator;
    inline for (WideTypes) |T| {
        const len: usize = 777;
        const src = try alloc.alloc(T, len);
        defer alloc.free(src);
        const expected = try alloc.alloc(T, len);
        defer alloc.free(expected);
        const collected = try alloc.alloc(T, len);
        defer alloc.free(collected);

        var rng = std.Random.DefaultPrng.init(0xA11CE +% @bitSizeOf(T));
        const r = rng.random();

        for (0..4) |pat| {
            for (src, 0..) |*p, i| {
                const keep = switch (pat) {
                    0 => r.uintLessThan(u32, 100) < 5,
                    1 => r.uintLessThan(u32, 100) < 50,
                    2 => r.uintLessThan(u32, 100) < 95,
                    else => ((i / 37) & 1) == 0,
                };
                p.* = makeVal(T, keep, i);
            }
            const ref = refFilter(T, src, expected);
            try equal(len, ref.consumed);

            for ([_]usize{ 1, 2, 3, 5, 7, 8, 13, 16, 31, 32, 63, 64, 127 }) |chunk_cap| {
                var chunk_storage: [127 + 32]T = undefined;
                const sent = sentinelOf(T);
                var consumed: usize = 0;
                var total_written: usize = 0;
                while (consumed < src.len) {
                    @memset(&chunk_storage, sent);
                    const dst_chunk = chunk_storage[16..][0..chunk_cap];
                    const res = z.filterInto(T, src[consumed..], dst_chunk, predGt(T).call);
                    try expect(res.consumed > 0);
                    try expect(res.written <= chunk_cap);
                    // No out-of-prefix overwrite inside chunk_storage
                    for (chunk_storage[0..16]) |v| try expect(bitEq(T, v, sent));
                    for (chunk_storage[16 + res.written ..]) |v| try expect(bitEq(T, v, sent));
                    @memcpy(collected[total_written..][0..res.written], dst_chunk[0..res.written]);
                    total_written += res.written;
                    consumed += res.consumed;
                }
                try equal(src.len, consumed);
                try equal(ref.written, total_written);
                for (expected[0..ref.written], collected[0..total_written]) |e, g| {
                    try expect(bitEq(T, e, g));
                }
            }
        }
    }
}

test "wide filterInto preserves IEEE-754 special values and signed/unsigned extremes" {
    // f32 special payloads: -0.0, +0.0, -inf, +inf, quiet NaN payloads, subnormals
    {
        const qnan1: f32 = @bitCast(@as(u32, 0x7fc1_2345));
        const qnan2: f32 = @bitCast(@as(u32, 0xffc0_9876));
        const neg_zero: f32 = @bitCast(@as(u32, 0x8000_0000));
        const subnorm: f32 = @bitCast(@as(u32, 0x0000_0001));
        const vals = [_]f32{ neg_zero, 0.0, subnorm, -1.0, 1.0, std.math.inf(f32), -std.math.inf(f32), qnan1, qnan2, 42.5 } ** 12;
        var dst: [vals.len]f32 = undefined;

        const gtZero = struct {
            fn call(comptime D: type, v: D.V) D.Mask {
                return D.gt(v, D.splat(0.0));
            }
        }.call;
        const neZero = struct {
            fn call(comptime D: type, v: D.V) D.Mask {
                return D.ne(v, D.splat(0.0));
            }
        }.call;

        const r_gt = z.filterInto(f32, &vals, &dst, gtZero);
        try equal(vals.len, r_gt.consumed);
        try equal(@as(usize, 4 * 12), r_gt.written);
        for (0..12) |k| {
            try expect(bitEq(f32, subnorm, dst[4 * k + 0]));
            try expect(bitEq(f32, 1.0, dst[4 * k + 1]));
            try expect(bitEq(f32, std.math.inf(f32), dst[4 * k + 2]));
            try expect(bitEq(f32, 42.5, dst[4 * k + 3]));
        }

        // ne(0.0) keeps NaNs and preserves their exact payload bits (and drops both +0.0 and -0.0).
        const r_ne = z.filterInto(f32, &vals, &dst, neZero);
        try equal(vals.len, r_ne.consumed);
        try equal(@as(usize, 8 * 12), r_ne.written);
        for (0..12) |k| {
            try expect(bitEq(f32, qnan1, dst[8 * k + 5]));
            try expect(bitEq(f32, qnan2, dst[8 * k + 6]));
        }
    }

    // f64 special payloads
    {
        const qnan1: f64 = @bitCast(@as(u64, 0x7ff8_1234_5678_9abc));
        const qnan2: f64 = @bitCast(@as(u64, 0xfff8_00ab_cdef_0123));
        const neg_zero: f64 = @bitCast(@as(u64, 0x8000_0000_0000_0000));
        const subnorm: f64 = @bitCast(@as(u64, 0x0000_0000_0000_0001));
        const vals = [_]f64{ neg_zero, 0.0, subnorm, -1.0, 1.0, std.math.inf(f64), -std.math.inf(f64), qnan1, qnan2, 42.5 } ** 12;
        var dst: [vals.len]f64 = undefined;

        const gtZero = struct {
            fn call(comptime D: type, v: D.V) D.Mask {
                return D.gt(v, D.splat(0.0));
            }
        }.call;
        const neZero = struct {
            fn call(comptime D: type, v: D.V) D.Mask {
                return D.ne(v, D.splat(0.0));
            }
        }.call;

        const r_gt = z.filterInto(f64, &vals, &dst, gtZero);
        try equal(vals.len, r_gt.consumed);
        try equal(@as(usize, 4 * 12), r_gt.written);
        for (0..12) |k| {
            try expect(bitEq(f64, subnorm, dst[4 * k + 0]));
            try expect(bitEq(f64, 1.0, dst[4 * k + 1]));
            try expect(bitEq(f64, std.math.inf(f64), dst[4 * k + 2]));
            try expect(bitEq(f64, 42.5, dst[4 * k + 3]));
        }

        const r_ne = z.filterInto(f64, &vals, &dst, neZero);
        try equal(vals.len, r_ne.consumed);
        try equal(@as(usize, 8 * 12), r_ne.written);
        for (0..12) |k| {
            try expect(bitEq(f64, qnan1, dst[8 * k + 5]));
            try expect(bitEq(f64, qnan2, dst[8 * k + 6]));
        }
    }

    // Signed & unsigned extremes (verifying signed vs unsigned comparison polarity).
    inline for (.{ u16, i16, u32, i32, u64, i64 }) |T| {
        const min_v = std.math.minInt(T);
        const max_v = std.math.maxInt(T);
        const mid_v: T = if (@typeInfo(T).int.signedness == .signed) 0 else (@as(T, 1) << (@bitSizeOf(T) - 1));
        const vals = [_]T{ min_v, mid_v -% 1, mid_v, mid_v +% 1, max_v } ** 20;
        var dst: [vals.len]T = undefined;
        const gtMid = struct {
            fn call(comptime D: type, v: D.V) D.Mask {
                return D.gt(v, D.splat(mid_v));
            }
        }.call;
        const res = z.filterInto(T, &vals, &dst, gtMid);
        try equal(vals.len, res.consumed);
        try equal(@as(usize, 2 * 20), res.written);
        for (0..20) |k| {
            try equal(mid_v +% 1, dst[2 * k + 0]);
            try equal(max_v, dst[2 * k + 1]);
        }
    }
}

test "wide filterInto works at comptime for all wide element types" {
    inline for (WideTypes) |T| {
        const result = comptime blk: {
            @setEvalBranchQuota(50_000);
            var src: [21]T = undefined;
            for (&src, 0..) |*p, i| p.* = makeVal(T, (i % 3) == 1, i);
            var dst_full: [21]T = undefined;
            const r_full = z.filterInto(T, &src, &dst_full, predGt(T).call);
            var dst_cap: [3]T = undefined;
            const r_cap = z.filterInto(T, &src, &dst_cap, predGt(T).call);
            var dst_zero: [0]T = .{};
            const r_zero = z.filterInto(T, &src, &dst_zero, predGt(T).call);
            break :blk .{ r_full, r_cap, r_zero, dst_cap };
        };
        try equal(z.FilterResult{ .consumed = 21, .written = 7 }, result[0]);
        try equal(z.FilterResult{ .consumed = 10, .written = 3 }, result[1]);
        try equal(z.FilterResult{ .consumed = 1, .written = 0 }, result[2]);
        try expect(bitEq(T, makeVal(T, true, 1), result[3][0]));
        try expect(bitEq(T, makeVal(T, true, 4), result[3][1]));
        try expect(bitEq(T, makeVal(T, true, 7), result[3][2]));
    }
}
