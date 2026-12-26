const std = @import("std");
const z = @import("../root.zig");

fn boundaryValues(comptime T: type) [15]T {
    const U = @Int(.unsigned, @bitSizeOf(T));
    const msb: U = @as(U, 1) << (@bitSizeOf(T) - 1);
    const max_u = std.math.maxInt(U);
    if (@typeInfo(T).int.signedness == .signed) {
        const min_v = std.math.minInt(T);
        const max_v = std.math.maxInt(T);
        return .{
            min_v,
            min_v + 1,
            min_v + 2,
            min_v >> 1,
            -2,
            -1,
            0,
            1,
            2,
            max_v >> 1,
            max_v - 2,
            max_v - 1,
            max_v,
            @bitCast(msb | 1),
            @bitCast((msb - 1) ^ 1),
        };
    }
    return .{
        0,
        1,
        2,
        3,
        msb - 2,
        msb - 1,
        msb,
        msb + 1,
        msb + 2,
        max_u >> 2,
        (max_u >> 1) + (max_u >> 2),
        max_u - 3,
        max_u - 2,
        max_u - 1,
        max_u,
    };
}

fn scalarSatAdd(comptime T: type, a: T, b: T) T {
    const sum = @as(i128, a) + @as(i128, b);
    return @intCast(std.math.clamp(sum, @as(i128, std.math.minInt(T)), @as(i128, std.math.maxInt(T))));
}

fn scalarSatSub(comptime T: type, a: T, b: T) T {
    const diff = @as(i128, a) - @as(i128, b);
    return @intCast(std.math.clamp(diff, @as(i128, std.math.minInt(T)), @as(i128, std.math.maxInt(T))));
}

fn scalarMulHigh(comptime T: type, a: T, b: T) T {
    const W = @Int(@typeInfo(T).int.signedness, @bitSizeOf(T) * 2);
    const prod = @as(W, a) * @as(W, b);
    return @truncate(prod >> @bitSizeOf(T));
}

fn scalarAvgFloor(comptime T: type, a: T, b: T) T {
    return @intCast(@divFloor(@as(i128, a) + @as(i128, b), 2));
}

fn scalarAvgCeil(comptime T: type, a: T, b: T) T {
    return @intCast(@divFloor(@as(i128, a) + @as(i128, b) + 1, 2));
}

noinline fn checkSatAndAvgBoundaries(comptime T: type, comptime N: usize) !void {
    const D = z.Block(T, .{ .fixed = N });
    const vals = boundaryValues(T);
    for (vals, 0..) |lv, i| {
        for (0..vals.len) |j| {
            var a: [N]T = undefined;
            var b: [N]T = undefined;
            for (0..N) |lane| {
                a[lane] = if (lane == 0) lv else vals[(i + lane) % vals.len];
                b[lane] = vals[(j + lane * 3) % vals.len];
            }
            std.mem.doNotOptimizeAway(&a);
            std.mem.doNotOptimizeAway(&b);
            const sa: [N]T = D.saturatingAdd(a, b);
            const ss: [N]T = D.saturatingSub(a, b);
            const af: [N]T = D.averageFloor(a, b);
            const ac: [N]T = D.averageCeil(a, b);
            const mh: [N]T = D.mulHigh(a, b);
            for (0..N) |lane| {
                try std.testing.expectEqual(scalarSatAdd(T, a[lane], b[lane]), sa[lane]);
                try std.testing.expectEqual(scalarSatSub(T, a[lane], b[lane]), ss[lane]);
                try std.testing.expectEqual(scalarAvgFloor(T, a[lane], b[lane]), af[lane]);
                try std.testing.expectEqual(scalarAvgCeil(T, a[lane], b[lane]), ac[lane]);
                try std.testing.expectEqual(scalarMulHigh(T, a[lane], b[lane]), mh[lane]);
            }
        }
    }
}

noinline fn checkWideningMulBoundaries(comptime T: type, comptime U: type, comptime N: usize) !void {
    const D = z.Block(T, .{ .fixed = N });
    const vals = boundaryValues(T);
    for (vals, 0..) |lv, i| {
        for (0..vals.len) |j| {
            var a: [N]T = undefined;
            var b: [N]T = undefined;
            for (0..N) |lane| {
                a[lane] = if (lane == 0) lv else vals[(i + lane) % vals.len];
                b[lane] = vals[(j + lane * 5) % vals.len];
            }
            std.mem.doNotOptimizeAway(&a);
            std.mem.doNotOptimizeAway(&b);
            const prod: [N]U = D.wideningMul(U, a, b);
            for (0..N) |lane| {
                try std.testing.expectEqual(@as(U, a[lane]) * @as(U, b[lane]), prod[lane]);
            }
        }
    }
}

test "arith exhaustive boundary matrix across 2..64 byte widths" {
    const byte_widths = [_]usize{ 2, 4, 8, 16, 32, 64 };
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64 }) |T| {
        inline for (byte_widths) |bw| {
            if (comptime bw >= @sizeOf(T) and (bw / @sizeOf(T)) <= 64) {
                try checkSatAndAvgBoundaries(T, bw / @sizeOf(T));
            }
        }
    }
    const pairs = .{
        .{ u8, u16 },
        .{ i8, i16 },
        .{ u16, u32 },
        .{ i16, i32 },
        .{ u32, u64 },
        .{ i32, i64 },
        .{ u8, u32 },
        .{ i8, i32 },
        .{ u16, u64 },
        .{ i16, i64 },
    };
    inline for (pairs) |pair| {
        const T = pair[0];
        const U = pair[1];
        inline for (byte_widths) |bw| {
            if (comptime bw >= @sizeOf(T) and (bw / @sizeOf(T)) <= 64) {
                try checkWideningMulBoundaries(T, U, bw / @sizeOf(T));
            }
        }
    }
}

test "arith exhaustive 8-bit wideningMul covers all 65536 operand pairs" {
    inline for (.{ .{ u8, u16 }, .{ i8, i16 } }) |pair| {
        const T = pair[0];
        const U = pair[1];
        inline for (.{ 16, 32, 64 }) |N| {
            const D = z.Block(T, .{ .fixed = N });
            const batches = 256 / N;
            for (0..256) |li| {
                const lv: T = @bitCast(@as(u8, @intCast(li)));
                for (0..batches) |batch| {
                    var right: [N]T = undefined;
                    for (&right, 0..) |*slot, lane| slot.* = @bitCast(@as(u8, @intCast(batch * N + lane)));
                    var left: [N]T = @splat(lv);
                    std.mem.doNotOptimizeAway(&left);
                    std.mem.doNotOptimizeAway(&right);
                    const prod: [N]U = D.wideningMul(U, left, right);
                    for (right, prod) |rv, pv| {
                        try std.testing.expectEqual(@as(U, lv) * @as(U, rv), pv);
                    }
                }
            }
        }
    }
}

noinline fn checkRandomVectors(comptime T: type, comptime N: usize, comptime count: usize, seed: u64) !void {
    const D = z.Block(T, .{ .fixed = N });
    const UBits = @Int(.unsigned, @bitSizeOf(T));
    var state = seed;
    for (0..count) |_| {
        var a: [N]T = undefined;
        var b: [N]T = undefined;
        for (0..N) |lane| {
            state = state *% 6364136223846793005 +% 1442695040888963407;
            a[lane] = @bitCast(@as(UBits, @truncate(state >> (64 - @bitSizeOf(T)))));
            state = state *% 6364136223846793005 +% 1442695040888963407;
            b[lane] = @bitCast(@as(UBits, @truncate(state >> (64 - @bitSizeOf(T)))));
        }
        std.mem.doNotOptimizeAway(&a);
        std.mem.doNotOptimizeAway(&b);
        const sa: [N]T = D.saturatingAdd(a, b);
        const ss: [N]T = D.saturatingSub(a, b);
        const mh: [N]T = D.mulHigh(a, b);
        const af: [N]T = D.averageFloor(a, b);
        const ac: [N]T = D.averageCeil(a, b);
        for (0..N) |lane| {
            try std.testing.expectEqual(scalarSatAdd(T, a[lane], b[lane]), sa[lane]);
            try std.testing.expectEqual(scalarSatSub(T, a[lane], b[lane]), ss[lane]);
            try std.testing.expectEqual(scalarMulHigh(T, a[lane], b[lane]), mh[lane]);
            try std.testing.expectEqual(scalarAvgFloor(T, a[lane], b[lane]), af[lane]);
            try std.testing.expectEqual(scalarAvgCeil(T, a[lane], b[lane]), ac[lane]);
        }
        if (comptime @bitSizeOf(T) <= 32) {
            const Wide = @Int(@typeInfo(T).int.signedness, @bitSizeOf(T) * 2);
            const wm: [N]Wide = D.wideningMul(Wide, a, b);
            for (0..N) |lane| {
                try std.testing.expectEqual(@as(Wide, a[lane]) * @as(Wide, b[lane]), wm[lane]);
            }
        }
    }
}

test "arith 100k random vectors match scalar across integer types and widths" {
    // 100,000 total random vectors spread across target types and 128b/256b/512b widths.
    try checkRandomVectors(i64, 2, 10_000, 0x1111_2222_3333_4444);
    try checkRandomVectors(i64, 4, 10_000, 0x2222_3333_4444_5555);
    try checkRandomVectors(i64, 8, 5_000, 0x3333_4444_5555_6666);
    try checkRandomVectors(u64, 2, 10_000, 0x4444_5555_6666_7777);
    try checkRandomVectors(u64, 4, 10_000, 0x5555_6666_7777_8888);
    try checkRandomVectors(i32, 4, 10_000, 0x6666_7777_8888_9999);
    try checkRandomVectors(i32, 8, 10_000, 0x7777_8888_9999_aaaa);
    try checkRandomVectors(i32, 16, 5_000, 0x8888_9999_aaaa_bbbb);
    try checkRandomVectors(u32, 4, 5_000, 0x9999_aaaa_bbbb_cccc);
    try checkRandomVectors(u32, 8, 5_000, 0xaaaa_bbbb_cccc_dddd);
    try checkRandomVectors(i16, 8, 5_000, 0xbbbb_cccc_dddd_eeee);
    try checkRandomVectors(i16, 16, 5_000, 0xcccc_dddd_eeee_ffff);
    try checkRandomVectors(u16, 8, 5_000, 0xdddd_eeee_ffff_0000);
    try checkRandomVectors(u16, 16, 5_000, 0xeeee_ffff_0000_1111);
}

test "arith comptime vs runtime equivalence across hardware widths" {
    inline for (.{
        .{ i64, 4 },
        .{ u64, 4 },
        .{ i32, 8 },
        .{ u32, 8 },
        .{ i16, 16 },
        .{ u16, 16 },
        .{ i8, 32 },
        .{ u8, 32 },
    }) |cfg| {
        const T = cfg[0];
        const N = cfg[1];
        const D = z.Block(T, .{ .fixed = N });
        const vals = comptime boundaryValues(T);
        const a_ct: D.V = comptime blk: {
            var arr: [N]T = undefined;
            for (&arr, 0..) |*s, i| s.* = vals[i % vals.len];
            break :blk arr;
        };
        const b_ct: D.V = comptime blk: {
            var arr: [N]T = undefined;
            for (&arr, 0..) |*s, i| s.* = vals[(i * 7 + 3) % vals.len];
            break :blk arr;
        };
        var a_rt: D.V = a_ct;
        var b_rt: D.V = b_ct;
        std.mem.doNotOptimizeAway(&a_rt);
        std.mem.doNotOptimizeAway(&b_rt);

        const sa_ct: [N]T = comptime D.saturatingAdd(a_ct, b_ct);
        const ss_ct: [N]T = comptime D.saturatingSub(a_ct, b_ct);
        const mh_ct: [N]T = comptime D.mulHigh(a_ct, b_ct);
        const af_ct: [N]T = comptime D.averageFloor(a_ct, b_ct);
        const ac_ct: [N]T = comptime D.averageCeil(a_ct, b_ct);

        const sa_rt: [N]T = D.saturatingAdd(a_rt, b_rt);
        const ss_rt: [N]T = D.saturatingSub(a_rt, b_rt);
        const mh_rt: [N]T = D.mulHigh(a_rt, b_rt);
        const af_rt: [N]T = D.averageFloor(a_rt, b_rt);
        const ac_rt: [N]T = D.averageCeil(a_rt, b_rt);

        try std.testing.expectEqualSlices(T, &sa_ct, &sa_rt);
        try std.testing.expectEqualSlices(T, &ss_ct, &ss_rt);
        try std.testing.expectEqualSlices(T, &mh_ct, &mh_rt);
        try std.testing.expectEqualSlices(T, &af_ct, &af_rt);
        try std.testing.expectEqualSlices(T, &ac_ct, &ac_rt);

        if (comptime @bitSizeOf(T) <= 32) {
            const Wide = @Int(@typeInfo(T).int.signedness, @bitSizeOf(T) * 2);
            const wm_ct: [N]Wide = comptime D.wideningMul(Wide, a_ct, b_ct);
            const wm_rt: [N]Wide = D.wideningMul(Wide, a_rt, b_rt);
            try std.testing.expectEqualSlices(Wide, &wm_ct, &wm_rt);
        }
    }
}
