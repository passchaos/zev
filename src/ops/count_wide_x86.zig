const std = @import("std");
const builtin = @import("builtin");
const blocks = @import("../block.zig");

const has_avx2 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
    std.Target.x86.featureSetHasAll(builtin.cpu.features, &.{ .avx2, .popcnt });

const has_sse2 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);

const has_sse42 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2);

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    const is_wide = T == u16 or T == i16 or T == u32 or T == i32 or T == f32 or T == u64 or T == i64 or T == f64;
    if (!is_wide) return false;
    const bytes = lanes * @sizeOf(T);
    if (has_avx2 and bytes == 32) return true;
    if (!has_avx2 and has_sse2 and bytes == 16) return true;
    return false;
}

inline fn pmovmskb128(v: @Vector(16, u8)) u32 {
    return @extern(*const fn (@Vector(16, u8)) callconv(.c) u32, .{ .name = "llvm.x86.sse2.pmovmskb.128" })(v);
}

inline fn pmovmskb256(v: @Vector(32, u8)) u32 {
    return @extern(*const fn (@Vector(32, u8)) callconv(.c) u32, .{ .name = "llvm.x86.avx2.pmovmskb" })(v);
}

inline fn movmskps128(v: @Vector(4, f32)) u32 {
    return @extern(*const fn (@Vector(4, f32)) callconv(.c) u32, .{ .name = "llvm.x86.sse.movmsk.ps" })(v);
}

inline fn movmskps256(v: @Vector(8, f32)) u32 {
    return @extern(*const fn (@Vector(8, f32)) callconv(.c) u32, .{ .name = "llvm.x86.avx.movmsk.ps.256" })(v);
}

inline fn movmskpd128(v: @Vector(2, f64)) u32 {
    return @extern(*const fn (@Vector(2, f64)) callconv(.c) u32, .{ .name = "llvm.x86.sse2.movmsk.pd" })(v);
}

inline fn movmskpd256(v: @Vector(4, f64)) u32 {
    return @extern(*const fn (@Vector(4, f64)) callconv(.c) u32, .{ .name = "llvm.x86.avx.movmsk.pd.256" })(v);
}

inline fn packsswb128(a: @Vector(8, i16), b: @Vector(8, i16)) @Vector(16, i8) {
    return @extern(*const fn (@Vector(8, i16), @Vector(8, i16)) callconv(.c) @Vector(16, i8), .{ .name = "llvm.x86.sse2.packsswb.128" })(a, b);
}

inline fn packsswb256(a: @Vector(16, i16), b: @Vector(16, i16)) @Vector(32, i8) {
    return @extern(*const fn (@Vector(16, i16), @Vector(16, i16)) callconv(.c) @Vector(32, i8), .{ .name = "llvm.x86.avx2.packsswb" })(a, b);
}

inline fn packssdw128(a: @Vector(4, i32), b: @Vector(4, i32)) @Vector(8, i16) {
    return @extern(*const fn (@Vector(4, i32), @Vector(4, i32)) callconv(.c) @Vector(8, i16), .{ .name = "llvm.x86.sse2.packssdw.128" })(a, b);
}

inline fn packssdw256(a: @Vector(8, i32), b: @Vector(8, i32)) @Vector(16, i16) {
    return @extern(*const fn (@Vector(8, i32), @Vector(8, i32)) callconv(.c) @Vector(16, i16), .{ .name = "llvm.x86.avx2.packssdw" })(a, b);
}

inline fn bitsPerLane(comptime T: type) comptime_int {
    return if (@sizeOf(T) == 2) 2 else 1;
}

inline fn laneShift(comptime T: type) comptime_int {
    return if (@sizeOf(T) == 2) 1 else 0;
}

inline fn maskRaw(comptime T: type, comptime lanes: usize, selected: @Vector(lanes, bool)) @Vector(lanes, @Int(.unsigned, @bitSizeOf(T))) {
    const U = @Int(.unsigned, @bitSizeOf(T));
    return @select(U, selected, @as(@Vector(lanes, U), @splat(std.math.maxInt(U))), @as(@Vector(lanes, U), @splat(0)));
}

inline fn maskBits(comptime T: type, comptime lanes: usize, selected: @Vector(lanes, bool)) u32 {
    const raw = maskRaw(T, lanes, selected);
    const bytes = lanes * @sizeOf(T);
    return switch (@sizeOf(T)) {
        2 => if (bytes == 32) pmovmskb256(@bitCast(raw)) else pmovmskb128(@bitCast(raw)),
        4 => if (bytes == 32) movmskps256(@bitCast(raw)) else movmskps128(@bitCast(raw)),
        8 => if (bytes == 32) movmskpd256(@bitCast(raw)) else movmskpd128(@bitCast(raw)),
        else => unreachable,
    };
}

inline fn dropShift(comptime T: type, comptime lanes: usize, len: usize) std.math.Log2Int(@Int(.unsigned, lanes * bitsPerLane(T))) {
    return @truncate((-%len) << laneShift(T));
}

// Repeat two exact in-bounds slices so every lane of the 16-byte vector holds a real input element.
inline fn loadPair16(comptime T: type, comptime elems: usize, first: *const [elems]T, second: *const [elems]T) @Vector(16 / @sizeOf(T), T) {
    const byte_w = elems * @sizeOf(T);
    const Word = @Int(.unsigned, 8 * byte_w);
    const words: @Vector(2, Word) = .{ @bitCast(first.*), @bitCast(second.*) };
    return @bitCast(std.simd.repeat(16 / byte_w, words));
}

// Placing the suffix first puts each input element exactly once in the low src.len lanes.
inline fn countPair16(comptime T: type, comptime elems: usize, src: []const T, comptime predicate: anytype) usize {
    const Half = blocks.Block(T, .{ .fixed = 16 / @sizeOf(T) });
    const first = src[0..elems];
    const last = src[src.len - elems ..][0..elems];
    const bits = maskBits(T, Half.N, predicate(Half, loadPair16(T, elems, last, first)).lanes);
    const active = (@as(u32, 1) << @intCast(src.len * bitsPerLane(T))) - 1;
    return @as(usize, @popCount(bits & active)) >> laneShift(T);
}

inline fn countShort(comptime T: type, comptime vec_bytes: usize, src: []const T, comptime predicate: anytype) usize {
    if (src.len == 0) return 0;
    const S = blocks.Block(T, .{ .fixed = 1 });
    if (src.len == 1) return @intFromBool(predicate(S, S.splat(src[0])).lanes[0]);
    if (comptime vec_bytes == 32) {
        const Half = blocks.Block(T, .{ .fixed = 16 / @sizeOf(T) });
        if (src.len >= Half.N) {
            const b_tail = maskBits(T, Half.N, predicate(Half, Half.load(src[src.len - Half.N ..])).lanes);
            if (src.len == Half.N) return @as(usize, @popCount(b_tail)) >> laneShift(T);
            const b_head = maskBits(T, Half.N, predicate(Half, Half.load(src)).lanes);
            const extra = (@as(u32, 1) << @intCast((src.len - Half.N) * bitsPerLane(T))) - 1;
            const half_bits = Half.N * bitsPerLane(T);
            return @as(usize, @popCount((b_tail << half_bits) | (b_head & extra))) >> laneShift(T);
        }
    }
    if (comptime @sizeOf(T) == 4) return countPair16(T, 2, src, predicate);
    if (comptime @sizeOf(T) == 2) {
        if (src.len >= 4) return countPair16(T, 4, src, predicate);
        return countPair16(T, 2, src, predicate);
    }
    unreachable;
}

// Pack 2 full 64-bit AVX2 vectors into 8 bits (in-lane vpackssdw + vmovmskps; bit order is
// permuted across 128-bit lanes, which preserves popcount and avoids vpermq).
inline fn pairBits64Avx2(comptime D: type, a: []const D.T, b: []const D.T, comptime predicate: anytype) u32 {
    const m0 = maskRaw(D.T, D.N, predicate(D, D.load(a)).lanes);
    const m1 = maskRaw(D.T, D.N, predicate(D, D.load(b)).lanes);
    return movmskps256(@bitCast(packssdw256(@bitCast(m0), @bitCast(m1))));
}

inline fn pairBits64Sse2(comptime D: type, a: []const D.T, b: []const D.T, comptime predicate: anytype) u32 {
    if (comptime !has_sse42 and (D.T == u64 or D.T == i64)) {
        const b0 = maskBits(D.T, D.N, predicate(D, D.load(a)).lanes);
        const b1 = maskBits(D.T, D.N, predicate(D, D.load(b)).lanes);
        return b0 | (b1 << 2);
    }
    const m0 = maskRaw(D.T, D.N, predicate(D, D.load(a)).lanes);
    const m1 = maskRaw(D.T, D.N, predicate(D, D.load(b)).lanes);
    return movmskps128(@bitCast(packssdw128(@bitCast(m0), @bitCast(m1))));
}

// Pack 4 full vectors for popcount without any cross-lane vpermq shuffles.
inline fn groupBits4Full(comptime D: type, src: []const D.T, comptime predicate: anytype) u32 {
    const T = D.T;
    if (comptime @sizeOf(T) == 4 and D.N == 8) {
        const m0 = maskRaw(T, D.N, predicate(D, D.load(src)).lanes);
        const m1 = maskRaw(T, D.N, predicate(D, D.load(src[D.N..])).lanes);
        const m2 = maskRaw(T, D.N, predicate(D, D.load(src[2 * D.N ..])).lanes);
        const m3 = maskRaw(T, D.N, predicate(D, D.load(src[3 * D.N ..])).lanes);
        const p01 = packssdw256(@bitCast(m0), @bitCast(m1));
        const p23 = packssdw256(@bitCast(m2), @bitCast(m3));
        return pmovmskb256(@bitCast(packsswb256(p01, p23)));
    }
    if (comptime @sizeOf(T) == 4 and D.N == 4) {
        const m0 = maskRaw(T, D.N, predicate(D, D.load(src)).lanes);
        const m1 = maskRaw(T, D.N, predicate(D, D.load(src[D.N..])).lanes);
        const m2 = maskRaw(T, D.N, predicate(D, D.load(src[2 * D.N ..])).lanes);
        const m3 = maskRaw(T, D.N, predicate(D, D.load(src[3 * D.N ..])).lanes);
        const p01 = packssdw128(@bitCast(m0), @bitCast(m1));
        const p23 = packssdw128(@bitCast(m2), @bitCast(m3));
        return pmovmskb128(@bitCast(packsswb128(p01, p23)));
    }
    if (comptime @sizeOf(T) == 8 and D.N == 4) {
        const b01 = pairBits64Avx2(D, src, src[D.N..], predicate);
        const b23 = pairBits64Avx2(D, src[2 * D.N ..], src[3 * D.N ..], predicate);
        return b01 | (b23 << 16);
    }
    if (comptime @sizeOf(T) == 8 and D.N == 2) {
        const b01 = pairBits64Sse2(D, src, src[D.N..], predicate);
        const b23 = pairBits64Sse2(D, src[2 * D.N ..], src[3 * D.N ..], predicate);
        return b01 | (b23 << 4);
    }
    const stride: comptime_int = if (@sizeOf(T) == 8) 8 else D.N;
    const b0 = maskBits(T, D.N, predicate(D, D.load(src)).lanes);
    const b1 = maskBits(T, D.N, predicate(D, D.load(src[D.N..])).lanes);
    const b2 = maskBits(T, D.N, predicate(D, D.load(src[2 * D.N ..])).lanes);
    const b3 = maskBits(T, D.N, predicate(D, D.load(src[3 * D.N ..])).lanes);
    return (b0 | (b1 << stride)) | ((b2 | (b3 << stride)) << (2 * stride));
}

// Pack 1..4 full/overlapping vectors of 32-bit or 64-bit elements into one u32 bitmask.
inline fn groupBits32or64(comptime D: type, src: []const D.T, start: usize, comptime predicate: anytype) u32 {
    const T = D.T;
    const len = src.len - start;
    const stride: comptime_int = if (@sizeOf(T) == 8 and D.N == 4) 8 else D.N;
    const b_last = maskBits(T, D.N, predicate(D, D.load(src[src.len - D.N ..])).lanes) >> dropShift(T, D.N, len);
    var combined: u32 = b_last;
    inline for (0..3) |i| {
        if (len > (i + 1) * D.N) {
            const bi = maskBits(T, D.N, predicate(D, D.load(src[start + i * D.N ..])).lanes);
            combined |= bi << @intCast((i + 1) * stride);
        }
    }
    return combined;
}

// Count 1..4*D.N elements starting at start, with src.len >= D.N so a full last vector is in-bounds.
inline fn countSmallGroup(comptime D: type, src: []const D.T, start: usize, comptime predicate: anytype) usize {
    const T = D.T;
    const len = src.len - start;
    if (len == D.N) {
        const b = maskBits(T, D.N, predicate(D, D.load(src[start..])).lanes);
        if (comptime @sizeOf(T) == 8 and D.N == 2) return b - (b >> 1);
        return @as(usize, @popCount(b)) >> laneShift(T);
    }
    if (comptime @sizeOf(T) != 2) {
        if (len == 2 * D.N) {
            if (comptime @sizeOf(T) == 8 and D.N == 4) {
                return @popCount(pairBits64Avx2(D, src[start..], src[start + D.N ..], predicate));
            }
            if (comptime @sizeOf(T) == 8 and D.N == 2) {
                return @popCount(pairBits64Sse2(D, src[start..], src[start + D.N ..], predicate));
            }
            const b0 = maskBits(T, D.N, predicate(D, D.load(src[start..])).lanes);
            const b1 = maskBits(T, D.N, predicate(D, D.load(src[start + D.N ..])).lanes);
            const shift: comptime_int = if (D.N == 4) 4 else 16;
            return @popCount(b0 | (b1 << shift));
        }
        if (len == 4 * D.N) return @popCount(groupBits4Full(D, src[start..], predicate));
        if (comptime D.N * @sizeOf(T) == 16) {
            if (len <= 2 * D.N) {
                const b0 = maskBits(T, D.N, predicate(D, D.load(src[start..])).lanes);
                const b_last = maskBits(T, D.N, predicate(D, D.load(src[src.len - D.N ..])).lanes) >> dropShift(T, D.N, len);
                return @popCount((b0 << D.N) | b_last);
            }
        }
        return @popCount(groupBits32or64(D, src, start, predicate));
    }
    const b_last = maskBits(T, D.N, predicate(D, D.load(src[src.len - D.N ..])).lanes) >> dropShift(T, D.N, len);
    if (comptime D.N == 16) {
        if (len <= D.N) return @as(usize, @popCount(b_last)) >> 1;
        if (len <= 2 * D.N) {
            const b0 = maskBits(T, D.N, predicate(D, D.load(src[start..])).lanes);
            return @as(usize, @popCount((@as(u64, b0) << 32) | b_last)) >> 1;
        }
        const m0 = maskRaw(T, D.N, predicate(D, D.load(src[start..])).lanes);
        const m1 = maskRaw(T, D.N, predicate(D, D.load(src[start + D.N ..])).lanes);
        const b01 = pmovmskb256(@bitCast(packsswb256(@bitCast(m0), @bitCast(m1))));
        var tail_bits: u64 = b_last;
        if (len > 3 * D.N) {
            const b2 = maskBits(T, D.N, predicate(D, D.load(src[start + 2 * D.N ..])).lanes);
            tail_bits |= @as(u64, b2) << 32;
        }
        return @as(usize, @popCount(b01)) + (@as(usize, @popCount(tail_bits)) >> 1);
    }
    var combined: u64 = b_last;
    inline for (0..3) |i| {
        if (len > (i + 1) * D.N) {
            const bi = maskBits(T, D.N, predicate(D, D.load(src[start + i * D.N ..])).lanes);
            combined |= @as(u64, bi) << @intCast((i + 1) * 16);
        }
    }
    return @as(usize, @popCount(combined)) >> 1;
}

// Count 5..8 vectors (4*N < len <= 8*N) without horizontal vector-reduction latency.
inline fn countMediumGroup(comptime D: type, src: []const D.T, comptime predicate: anytype) usize {
    const T = D.T;
    const N = D.N;
    if (comptime @sizeOf(T) == 2 and N == 16) {
        const m0 = maskRaw(T, N, predicate(D, D.load(src)).lanes);
        const m1 = maskRaw(T, N, predicate(D, D.load(src[N..])).lanes);
        const m2 = maskRaw(T, N, predicate(D, D.load(src[2 * N ..])).lanes);
        const m3 = maskRaw(T, N, predicate(D, D.load(src[3 * N ..])).lanes);
        const b01 = pmovmskb256(@bitCast(packsswb256(@bitCast(m0), @bitCast(m1))));
        const b23 = pmovmskb256(@bitCast(packsswb256(@bitCast(m2), @bitCast(m3))));
        const first4: usize = @popCount((@as(u64, b23) << 32) | b01);
        return first4 + countSmallGroup(D, src, 4 * N, predicate);
    }
    if (comptime (@sizeOf(T) == 4 or @sizeOf(T) == 8) and N * @sizeOf(T) == 16) {
        const lo: u32 = groupBits4Full(D, src, predicate);
        const hi: u32 = if (src.len == 8 * N)
            groupBits4Full(D, src[4 * N ..], predicate)
        else
            groupBits32or64(D, src, 4 * N, predicate);
        const shift: comptime_int = if (@sizeOf(T) == 8) 8 else 16;
        return @popCount((hi << shift) | lo);
    }
    if (comptime @sizeOf(T) == 4 or @sizeOf(T) == 8) {
        const lo: u64 = groupBits4Full(D, src, predicate);
        const hi: u64 = if (src.len == 8 * N)
            groupBits4Full(D, src[4 * N ..], predicate)
        else
            groupBits32or64(D, src, 4 * N, predicate);
        return @popCount((hi << 32) | lo);
    }
    return countSmallGroup(D, src[0 .. 4 * N], 0, predicate) + countSmallGroup(D, src, 4 * N, predicate);
}

inline fn reduceAcc4(
    comptime T: type,
    comptime lanes: usize,
    a0: @Vector(lanes, @Int(.unsigned, @bitSizeOf(T))),
    a1: @Vector(lanes, @Int(.unsigned, @bitSizeOf(T))),
    a2: @Vector(lanes, @Int(.unsigned, @bitSizeOf(T))),
    a3: @Vector(lanes, @Int(.unsigned, @bitSizeOf(T))),
) usize {
    const sum = (a0 +% a1) +% (a2 +% a3);
    if (comptime @sizeOf(T) == 2) {
        const ones: @Vector(lanes, i16) = @splat(1);
        const pairs: @Vector(lanes / 2, i32) = if (comptime lanes == 16)
            @extern(*const fn (@Vector(16, i16), @Vector(16, i16)) callconv(.c) @Vector(8, i32), .{
                .name = "llvm.x86.avx2.pmadd.wd",
            })(@bitCast(sum), ones)
        else
            @extern(*const fn (@Vector(8, i16), @Vector(8, i16)) callconv(.c) @Vector(4, i32), .{
                .name = "llvm.x86.sse2.pmadd.wd",
            })(@bitCast(sum), ones);
        return @intCast(@reduce(.Add, @as(@Vector(lanes / 2, u32), @bitCast(pairs))));
    }
    return @intCast(@reduce(.Add, sum));
}

inline fn maxSingleBatches(comptime T: type) comptime_int {
    // 16-bit: 4 * 8190 + 3 = 32763 <= maxInt(i16) (32767) -> single signed pmaddwd never overflows.
    // 32-bit: 8 * (4 * 2^26 + 3) < maxInt(u32) -> single u32 horizontal reduction never overflows.
    return if (@sizeOf(T) == 2) 8190 else (1 << 26);
}

inline fn accumulateSinglePass(
    comptime T: type,
    comptime N: usize,
    cur_in: [*]const T,
    rem_in: usize,
    src: []const T,
    comptime guaranteed_nonempty: bool,
    comptime predicate: anytype,
) usize {
    const D = blocks.Block(T, .{ .fixed = N });
    const U = @Int(.unsigned, @bitSizeOf(T));
    const Acc = @Vector(N, U);
    const step8 = 8 * N;
    const step4 = 4 * N;

    var cur = cur_in;
    var rem = rem_in;

    if (comptime !has_sse42 and (T == u64 or T == i64) and N == 2) {
        var total: usize = 0;
        const n4 = rem & ~@as(usize, step4 - 1);
        const end = cur + n4;
        if (guaranteed_nonempty) {
            while (true) {
                inline for (0..4) |k| {
                    const b = maskBits(T, N, predicate(D, D.load((cur + k * N)[0..N])).lanes);
                    total += b - (b >> 1);
                }
                cur += step4;
                if (@intFromPtr(cur) >= @intFromPtr(end)) break;
            }
        } else {
            while (@intFromPtr(cur) < @intFromPtr(end)) : (cur += step4) {
                inline for (0..4) |k| {
                    const b = maskBits(T, N, predicate(D, D.load((cur + k * N)[0..N])).lanes);
                    total += b - (b >> 1);
                }
            }
        }
        rem &= step4 - 1;
        while (rem >= N) {
            const b = maskBits(T, N, predicate(D, D.load(cur[0..N])).lanes);
            total += b - (b >> 1);
            cur += N;
            rem -= N;
        }
        if (rem != 0) {
            const b_last = maskBits(T, N, predicate(D, D.load(src[src.len - N ..])).lanes) >> dropShift(T, N, rem);
            total += b_last;
        }
        return total;
    }

    var a0: Acc = @splat(0);
    var a1: Acc = @splat(0);
    var a2: Acc = @splat(0);
    var a3: Acc = @splat(0);

    if (comptime @sizeOf(T) == 2) {
        const n4 = rem & ~@as(usize, step4 - 1);
        const end = cur + n4;
        if (guaranteed_nonempty) {
            while (true) {
                inline for (.{ &a0, &a1, &a2, &a3 }, 0..) |acc, k| {
                    acc.* -%= maskRaw(T, N, predicate(D, D.load((cur + k * N)[0..N])).lanes);
                }
                cur += step4;
                if (@intFromPtr(cur) >= @intFromPtr(end)) break;
            }
        } else {
            while (@intFromPtr(cur) < @intFromPtr(end)) : (cur += step4) {
                inline for (.{ &a0, &a1, &a2, &a3 }, 0..) |acc, k| {
                    acc.* -%= maskRaw(T, N, predicate(D, D.load((cur + k * N)[0..N])).lanes);
                }
            }
        }
        rem &= step4 - 1;
    } else {
        const n8 = rem & ~@as(usize, step8 - 1);
        const end = cur + n8;
        if (guaranteed_nonempty) {
            while (true) {
                inline for (0..2) |half| {
                    inline for (.{ &a0, &a1, &a2, &a3 }, 0..) |acc, k| {
                        acc.* -%= maskRaw(T, N, predicate(D, D.load((cur + (half * 4 + k) * N)[0..N])).lanes);
                    }
                }
                cur += step8;
                if (@intFromPtr(cur) >= @intFromPtr(end)) break;
            }
        } else {
            while (@intFromPtr(cur) < @intFromPtr(end)) : (cur += step8) {
                inline for (0..2) |half| {
                    inline for (.{ &a0, &a1, &a2, &a3 }, 0..) |acc, k| {
                        acc.* -%= maskRaw(T, N, predicate(D, D.load((cur + (half * 4 + k) * N)[0..N])).lanes);
                    }
                }
            }
        }
        rem &= step8 - 1;
    }

    if (rem >= N) {
        if (comptime @sizeOf(T) != 2) {
            if (rem >= step4) {
                inline for (.{ &a0, &a1, &a2, &a3 }, 0..) |acc, k| {
                    acc.* -%= maskRaw(T, N, predicate(D, D.load((cur + k * N)[0..N])).lanes);
                }
                cur += step4;
                rem -= step4;
            }
        }
        if (rem >= 2 * N) {
            a0 -%= maskRaw(T, N, predicate(D, D.load(cur[0..N])).lanes);
            a1 -%= maskRaw(T, N, predicate(D, D.load((cur + N)[0..N])).lanes);
            cur += 2 * N;
            rem -= 2 * N;
        }
        if (rem >= N) {
            a2 -%= maskRaw(T, N, predicate(D, D.load(cur[0..N])).lanes);
            rem -= N;
        }
    }

    var total = reduceAcc4(T, N, a0, a1, a2, a3);
    if (rem != 0) {
        const b_last = maskBits(T, N, predicate(D, D.load(src[src.len - N ..])).lanes) >> dropShift(T, N, rem);
        if (comptime @sizeOf(T) == 8 and N == 2) {
            total += b_last;
        } else {
            total += @as(usize, @popCount(b_last)) >> laneShift(T);
        }
    }
    return total;
}

noinline fn countHugeTail(
    comptime T: type,
    comptime N: usize,
    cur_in: [*]const T,
    rem_in: usize,
    src_ptr: [*]const T,
    src_len: usize,
    prefix: usize,
    comptime predicate: anytype,
) usize {
    const D = blocks.Block(T, .{ .fixed = N });
    const U = @Int(.unsigned, @bitSizeOf(T));
    const Acc = @Vector(N, U);
    const step4 = 4 * N;
    const max_chunk = maxSingleBatches(T) * step4;

    var cur = cur_in;
    var rem = rem_in;
    var total = prefix;
    while (rem > max_chunk) {
        var a0: Acc = @splat(0);
        var a1: Acc = @splat(0);
        var a2: Acc = @splat(0);
        var a3: Acc = @splat(0);
        const end = cur + max_chunk;
        while (@intFromPtr(cur) < @intFromPtr(end)) : (cur += step4) {
            inline for (.{ &a0, &a1, &a2, &a3 }, 0..) |acc, k| {
                acc.* -%= maskRaw(T, N, predicate(D, D.load((cur + k * N)[0..N])).lanes);
            }
        }
        total += reduceAcc4(T, N, a0, a1, a2, a3);
        rem -= max_chunk;
    }
    return total + accumulateSinglePass(T, N, cur, rem, src_ptr[0..src_len], false, predicate);
}

pub inline fn count(comptime T: type, src: []const T, comptime predicate: anytype) usize {
    const vec_bytes: usize = if (comptime has_avx2) 32 else 16;
    const N = vec_bytes / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });

    // Single top-level check lets medium/large slices (>8 vectors) fall straight into the hot loop.
    if (src.len <= 8 * N) {
        if (src.len <= 4 * N) {
            if (src.len < N) return countShort(T, vec_bytes, src, predicate);
            return countSmallGroup(D, src, 0, predicate);
        }
        return countMediumGroup(D, src, predicate);
    }

    var prefix: usize = 0;
    var cur = src.ptr;
    var rem = src.len;

    if (src.len >= 64 * N) {
        const lead_bytes = -%@intFromPtr(src.ptr) & (vec_bytes - 1);
        if (lead_bytes != 0) {
            const lead = lead_bytes / @sizeOf(T);
            const bits = maskBits(T, N, predicate(D, D.load(src)).lanes);
            const active = (@as(u32, 1) << @intCast(lead * bitsPerLane(T))) - 1;
            prefix = if (comptime @sizeOf(T) == 8 and N == 2)
                bits & active
            else
                @as(usize, @popCount(bits & active)) >> laneShift(T);
            cur += lead;
            rem -= lead;
        }
        if (comptime @sizeOf(T) != 8) {
            const max_chunk = maxSingleBatches(T) * (4 * N);
            if (rem > max_chunk) {
                @branchHint(.cold);
                return countHugeTail(T, N, cur, rem, src.ptr, src.len, prefix, predicate);
            }
        }
    }

    return prefix + accumulateSinglePass(T, N, cur, rem, src, true, predicate);
}
