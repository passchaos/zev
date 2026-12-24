const std = @import("std");
const builtin = @import("builtin");

const has_sse2 = builtin.cpu.arch == .x86_64 and
    builtin.zig_backend == .stage2_llvm and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
const has_sse41 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_1);
const has_sse42 = has_sse41 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2);
const has_avx2 = has_sse42 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

pub const supported = has_sse2;

const V4i64 = @Vector(4, i64);
const V4u64 = @Vector(4, u64);
const V2i64 = @Vector(2, i64);
const V2u64 = @Vector(2, u64);
const SIGN64: u64 = @as(u64, 1) << 63;

inline fn loadV(comptime V: type, ptr: [*]const @typeInfo(V).vector.child) V {
    return @as(*align(1) const V, @ptrCast(ptr)).*;
}

/// Non-empty integer extrema fast path for x86-64 (SSE2 / SSE4.1 / SSE4.2 / AVX2).
/// Caller guarantees `src.len >= 1` and `!@inComptime()`.
/// Uses scalar out-parameters internally so Zig emits a single struct return
/// with zero stack spills on short/medium paths.
pub inline fn minMaxNonEmpty(comptime T: type, comptime Result: type, src: []const T) Result {
    var min_val: T = undefined;
    var max_val: T = undefined;
    if (comptime @bitSizeOf(T) == 64) {
        if (comptime has_avx2) {
            avx2MinMax64(T, src.ptr, src.len, &min_val, &max_val);
        } else if (comptime has_sse42) {
            sse42MinMax64(T, src.ptr, src.len, &min_val, &max_val);
        } else {
            scalarMinMax64(T, src.ptr, src.len, &min_val, &max_val);
        }
    } else if (comptime has_avx2) {
        avx2MinMaxNarrow(T, src.ptr, src.len, &min_val, &max_val);
    } else {
        sseMinMaxNarrow(T, src.ptr, src.len, &min_val, &max_val);
    }
    return .{ .minimum = min_val, .maximum = max_val };
}

// ============================================================================
// Scalar tiny helpers
// ============================================================================

inline fn tiny3(comptime T: type, ptr: [*]const T, len: usize, min_out: *T, max_out: *T) void {
    var lo = ptr[0];
    var hi = lo;
    if (len >= 2) {
        const b = ptr[1];
        lo = @min(lo, b);
        hi = @max(hi, b);
        if (len >= 3) {
            const c = ptr[2];
            lo = @min(lo, c);
            hi = @max(hi, c);
        }
    }
    min_out.* = lo;
    max_out.* = hi;
}

inline fn tiny4(comptime T: type, ptr: [*]const T, len: usize, min_out: *T, max_out: *T) void {
    if (len == 4) {
        const a0 = ptr[0];
        const a1 = ptr[1];
        const a2 = ptr[2];
        const a3 = ptr[3];
        min_out.* = @min(@min(a0, a1), @min(a2, a3));
        max_out.* = @max(@max(a0, a1), @max(a2, a3));
        return;
    }
    tiny3(T, ptr, len, min_out, max_out);
}

// ============================================================================
// 64-bit AVX2: Sign-bit bias loop invariant + 2x2 pairwise tournament
// + integer-domain bitwise select (zero vblendvpd in the bulk loop)
// ============================================================================

inline fn loadBiased64x4(comptime T: type, ptr: [*]const T) V4i64 {
    if (comptime T == i64) return loadV(V4i64, ptr);
    const bias: V4u64 = @splat(SIGN64);
    return @bitCast(loadV(V4u64, ptr) ^ bias);
}

inline fn unbiasScalar64(comptime T: type, v: i64) T {
    if (comptime T == i64) return v;
    return @as(u64, @bitCast(v)) ^ SIGN64;
}

inline fn pairBit(comptime V: type, a: V, b: V) struct { lo: V, hi: V } {
    const Child = @typeInfo(V).vector.child;
    const m = @select(Child, a > b, @as(V, @splat(-1)), @as(V, @splat(0)));
    const d = (a ^ b) & m;
    return .{ .lo = a ^ d, .hi = b ^ d };
}

inline fn bitMin64x4(a: V4i64, b: V4i64) V4i64 {
    // a > b ? b : a == a ^ ((a ^ b) & (a > b)) — stays in integer SIMD domain.
    var dst: V4i64 = undefined;
    var tmp: V4i64 = undefined;
    asm (
        \\vpcmpgtq %[b], %[a], %[dst]
        \\vpxor %[b], %[a], %[tmp]
        \\vpand %[tmp], %[dst], %[dst]
        \\vpxor %[a], %[dst], %[dst]
        : [dst] "=&x" (dst),
          [tmp] "=&x" (tmp),
        : [a] "x" (a),
          [b] "x" (b),
    );
    return dst;
}

inline fn bitMax64x4(a: V4i64, b: V4i64) V4i64 {
    // b > a ? b : a == a ^ ((a ^ b) & (b > a)) — stays in integer SIMD domain.
    var dst: V4i64 = undefined;
    var tmp: V4i64 = undefined;
    asm (
        \\vpcmpgtq %[a], %[b], %[dst]
        \\vpxor %[b], %[a], %[tmp]
        \\vpand %[tmp], %[dst], %[dst]
        \\vpxor %[a], %[dst], %[dst]
        : [dst] "=&x" (dst),
          [tmp] "=&x" (tmp),
        : [a] "x" (a),
          [b] "x" (b),
    );
    return dst;
}

inline fn reduce64x4Gpr(comptime T: type, min_v: V4i64, max_v: V4i64, min_out: *T, max_out: *T) void {
    const min_lo: V2i64 = @shuffle(i64, min_v, undefined, [2]i32{ 0, 1 });
    const min_hi: V2i64 = @shuffle(i64, min_v, undefined, [2]i32{ 2, 3 });
    const min2 = @min(min_lo, min_hi);
    const max_lo: V2i64 = @shuffle(i64, max_v, undefined, [2]i32{ 0, 1 });
    const max_hi: V2i64 = @shuffle(i64, max_v, undefined, [2]i32{ 2, 3 });
    const max2 = @max(max_lo, max_hi);
    min_out.* = unbiasScalar64(T, @min(min2[0], min2[1]));
    max_out.* = unbiasScalar64(T, @max(max2[0], max2[1]));
}

inline fn avx2MinMax64(comptime T: type, ptr: [*]const T, len: usize, min_out: *T, max_out: *T) void {
    if (len <= 4) {
        tiny4(T, ptr, len, min_out, max_out);
        return;
    }
    if (len <= 8) {
        const p = pairBit(V4i64, loadBiased64x4(T, ptr), loadBiased64x4(T, ptr + len - 4));
        reduce64x4Gpr(T, p.lo, p.hi, min_out, max_out);
        return;
    }
    if (len <= 16) {
        const p0 = pairBit(V4i64, loadBiased64x4(T, ptr), loadBiased64x4(T, ptr + 4));
        const p1 = pairBit(V4i64, loadBiased64x4(T, ptr + len - 8), loadBiased64x4(T, ptr + len - 4));
        reduce64x4Gpr(T, bitMin64x4(p0.lo, p1.lo), bitMax64x4(p0.hi, p1.hi), min_out, max_out);
        return;
    }
    const init0 = pairBit(V4i64, loadBiased64x4(T, ptr), loadBiased64x4(T, ptr + 4));
    const init1 = pairBit(V4i64, loadBiased64x4(T, ptr + 8), loadBiased64x4(T, ptr + 12));
    var min0 = init0.lo;
    var max0 = init0.hi;
    var min1 = init1.lo;
    var max1 = init1.hi;
    var p = ptr + 16;
    const end = ptr + (len & ~@as(usize, 15));
    while (p != end) : (p += 16) {
        const p0 = pairBit(V4i64, loadBiased64x4(T, p), loadBiased64x4(T, p + 4));
        const p1 = pairBit(V4i64, loadBiased64x4(T, p + 8), loadBiased64x4(T, p + 12));
        min0 = bitMin64x4(min0, p0.lo);
        max0 = bitMax64x4(max0, p0.hi);
        min1 = bitMin64x4(min1, p1.lo);
        max1 = bitMax64x4(max1, p1.hi);
    }
    const rem = len & 15;
    if (rem != 0) {
        var r = rem;
        if (r > 8) {
            const p0 = pairBit(V4i64, loadBiased64x4(T, p), loadBiased64x4(T, p + 4));
            min0 = bitMin64x4(min0, p0.lo);
            max0 = bitMax64x4(max0, p0.hi);
            p += 8;
            r -= 8;
        }
        if (r > 4) {
            const p1 = pairBit(V4i64, loadBiased64x4(T, p), loadBiased64x4(T, ptr + len - 4));
            min1 = bitMin64x4(min1, p1.lo);
            max1 = bitMax64x4(max1, p1.hi);
        } else {
            const v = loadBiased64x4(T, ptr + len - 4);
            min1 = bitMin64x4(min1, v);
            max1 = bitMax64x4(max1, v);
        }
    }
    reduce64x4Gpr(T, bitMin64x4(min0, min1), bitMax64x4(max0, max1), min_out, max_out);
}

// ============================================================================
// 64-bit SSE4.2 (v2) & SSE2 (baseline)
// ============================================================================

inline fn loadBiased64x2(comptime T: type, ptr: [*]const T) V2i64 {
    if (comptime T == i64) return loadV(V2i64, ptr);
    const bias: V2u64 = @splat(SIGN64);
    return @bitCast(loadV(V2u64, ptr) ^ bias);
}

inline fn sse42MinMax64(comptime T: type, ptr: [*]const T, len: usize, min_out: *T, max_out: *T) void {
    if (len <= 4) {
        tiny4(T, ptr, len, min_out, max_out);
        return;
    }
    if (len < 8) {
        const p0 = pairBit(V2i64, loadBiased64x2(T, ptr), loadBiased64x2(T, ptr + 2));
        const p1 = pairBit(V2i64, loadBiased64x2(T, ptr + len - 4), loadBiased64x2(T, ptr + len - 2));
        const lo = @min(p0.lo, p1.lo);
        const hi = @max(p0.hi, p1.hi);
        min_out.* = unbiasScalar64(T, @min(lo[0], lo[1]));
        max_out.* = unbiasScalar64(T, @max(hi[0], hi[1]));
        return;
    }
    const init0 = pairBit(V2i64, loadBiased64x2(T, ptr), loadBiased64x2(T, ptr + 2));
    const init1 = pairBit(V2i64, loadBiased64x2(T, ptr + 4), loadBiased64x2(T, ptr + 6));
    var min0 = init0.lo;
    var max0 = init0.hi;
    var min1 = init1.lo;
    var max1 = init1.hi;
    var p = ptr + 8;
    const end = ptr + (len & ~@as(usize, 7));
    while (p != end) : (p += 8) {
        const p0 = pairBit(V2i64, loadBiased64x2(T, p), loadBiased64x2(T, p + 2));
        const p1 = pairBit(V2i64, loadBiased64x2(T, p + 4), loadBiased64x2(T, p + 6));
        min0 = @min(min0, p0.lo);
        max0 = @max(max0, p0.hi);
        min1 = @min(min1, p1.lo);
        max1 = @max(max1, p1.hi);
    }
    const rem = len & 7;
    if (rem != 0) {
        var r = rem;
        if (r > 4) {
            const p0 = pairBit(V2i64, loadBiased64x2(T, p), loadBiased64x2(T, p + 2));
            min0 = @min(min0, p0.lo);
            max0 = @max(max0, p0.hi);
            p += 4;
            r -= 4;
        }
        if (r > 2) {
            const p1 = pairBit(V2i64, loadBiased64x2(T, p), loadBiased64x2(T, ptr + len - 2));
            min1 = @min(min1, p1.lo);
            max1 = @max(max1, p1.hi);
        } else {
            const v = loadBiased64x2(T, ptr + len - 2);
            min1 = @min(min1, v);
            max1 = @max(max1, v);
        }
    }
    const lo = @min(min0, min1);
    const hi = @max(max0, max1);
    min_out.* = unbiasScalar64(T, @min(lo[0], lo[1]));
    max_out.* = unbiasScalar64(T, @max(hi[0], hi[1]));
}

inline fn scalarMinMax64(comptime T: type, ptr: [*]const T, len: usize, min_out: *T, max_out: *T) void {
    if (len <= 4) {
        tiny4(T, ptr, len, min_out, max_out);
        return;
    }
    var min0 = @min(ptr[0], ptr[1]);
    var max0 = @max(ptr[0], ptr[1]);
    var min1 = @min(ptr[2], ptr[3]);
    var max1 = @max(ptr[2], ptr[3]);
    var p = ptr + 4;
    const end = ptr + (len & ~@as(usize, 3));
    while (p != end) : (p += 4) {
        const gt0 = p[0] > p[1];
        min0 = @min(min0, if (gt0) p[1] else p[0]);
        max0 = @max(max0, if (gt0) p[0] else p[1]);

        const gt1 = p[2] > p[3];
        min1 = @min(min1, if (gt1) p[3] else p[2]);
        max1 = @max(max1, if (gt1) p[2] else p[3]);
    }
    const stop = ptr + len;
    while (p != stop) : (p += 1) {
        min0 = @min(min0, p[0]);
        max0 = @max(max0, p[0]);
    }
    min_out.* = @min(min0, min1);
    max_out.* = @max(max0, max1);
}

// ============================================================================
// Shared horizontal shuffle reductions & sub-128 short path (SSE4.1+ / AVX2)
// ============================================================================

inline fn shufReduce4(comptime W: type, lo_v: @Vector(4, W), hi_v: @Vector(4, W)) struct { min: W, max: W } {
    const a_lo = @min(lo_v, @shuffle(W, lo_v, undefined, [4]i32{ 2, 3, 0, 1 }));
    const b_lo = @min(a_lo, @shuffle(W, a_lo, undefined, [4]i32{ 1, 0, 3, 2 }));
    const a_hi = @max(hi_v, @shuffle(W, hi_v, undefined, [4]i32{ 2, 3, 0, 1 }));
    const b_hi = @max(a_hi, @shuffle(W, a_hi, undefined, [4]i32{ 1, 0, 3, 2 }));
    return .{ .min = b_lo[0], .max = b_hi[0] };
}

inline fn shufReduce8(comptime W: type, lo_v: @Vector(8, W), hi_v: @Vector(8, W)) struct { min: W, max: W } {
    // 3-step immediate shuffle tree: zero .rodata loads and avoids vphminposuw Port-0 bottleneck.
    const a_lo = @min(lo_v, @shuffle(W, lo_v, undefined, [8]i32{ 4, 5, 6, 7, 0, 1, 2, 3 }));
    const b_lo = @min(a_lo, @shuffle(W, a_lo, undefined, [8]i32{ 2, 3, 0, 1, 6, 7, 4, 5 }));
    const c_lo = @min(b_lo, @shuffle(W, b_lo, undefined, [8]i32{ 1, 0, 3, 2, 5, 4, 7, 6 }));
    const a_hi = @max(hi_v, @shuffle(W, hi_v, undefined, [8]i32{ 4, 5, 6, 7, 0, 1, 2, 3 }));
    const b_hi = @max(a_hi, @shuffle(W, a_hi, undefined, [8]i32{ 2, 3, 0, 1, 6, 7, 4, 5 }));
    const c_hi = @max(b_hi, @shuffle(W, b_hi, undefined, [8]i32{ 1, 0, 3, 2, 5, 4, 7, 6 }));
    return .{ .min = c_lo[0], .max = c_hi[0] };
}

/// Handles 4 <= len < 16/@sizeOf(T) for 8-bit and 16-bit elements on SSE4.1+ / AVX2.
inline fn shortSub128(comptime T: type, ptr: [*]const T, len: usize, min_out: *T, max_out: *T) void {
    if (comptime @sizeOf(T) == 1) {
        const Word = @Int(@typeInfo(T).int.signedness, 16);
        if (len >= 8) {
            const a = loadV(@Vector(8, T), ptr);
            const b = loadV(@Vector(8, T), ptr + len - 8);
            const r = shufReduce8(Word, @min(a, b), @max(a, b));
            min_out.* = @intCast(r.min);
            max_out.* = @intCast(r.max);
            return;
        }
        const a = loadV(@Vector(4, T), ptr);
        const b = loadV(@Vector(4, T), ptr + len - 4);
        const r = shufReduce4(Word, @min(a, b), @max(a, b));
        min_out.* = @intCast(r.min);
        max_out.* = @intCast(r.max);
        return;
    }
    if (comptime @sizeOf(T) == 2) {
        const a = loadV(@Vector(4, T), ptr);
        const b = loadV(@Vector(4, T), ptr + len - 4);
        const r = shufReduce4(T, @min(a, b), @max(a, b));
        min_out.* = r.min;
        max_out.* = r.max;
        return;
    }
    unreachable;
}

inline fn reduce128(comptime T: type, lo: @Vector(16 / @sizeOf(T), T), hi: @Vector(16 / @sizeOf(T), T), min_out: *T, max_out: *T) void {
    if (comptime T == i16 or T == u16) {
        const r = shufReduce8(T, lo, hi);
        min_out.* = r.min;
        max_out.* = r.max;
        return;
    }
    min_out.* = @reduce(.Min, lo);
    max_out.* = @reduce(.Max, hi);
}

inline fn reduce256(comptime T: type, lo: @Vector(32 / @sizeOf(T), T), hi: @Vector(32 / @sizeOf(T), T), min_out: *T, max_out: *T) void {
    if (comptime T == i16) {
        const lo0: @Vector(8, i16) = @shuffle(i16, lo, undefined, [8]i32{ 0, 1, 2, 3, 4, 5, 6, 7 });
        const lo1: @Vector(8, i16) = @shuffle(i16, lo, undefined, [8]i32{ 8, 9, 10, 11, 12, 13, 14, 15 });
        const hi0: @Vector(8, i16) = @shuffle(i16, hi, undefined, [8]i32{ 0, 1, 2, 3, 4, 5, 6, 7 });
        const hi1: @Vector(8, i16) = @shuffle(i16, hi, undefined, [8]i32{ 8, 9, 10, 11, 12, 13, 14, 15 });
        const r = shufReduce8(i16, @min(lo0, lo1), @max(hi0, hi1));
        min_out.* = r.min;
        max_out.* = r.max;
        return;
    }
    min_out.* = @reduce(.Min, lo);
    max_out.* = @reduce(.Max, hi);
}

// ============================================================================
// 8/16/32-bit AVX2:
// - Non-loop fast paths up to 8*N (zero frame setup / callee-saved pushes)
// - 4-acc pairwise 2x unrolled (256B/iter, power-of-two stride -> zero mulxq)
// - Strictly in-bounds L2 prefetch (>= 32 KiB) for peak L2 bandwidth on P & E cores
// ============================================================================

inline fn stepPairwise4x2(
    comptime T: type,
    comptime N: usize,
    p: [*]const T,
    min0: *@Vector(N, T),
    max0: *@Vector(N, T),
    min1: *@Vector(N, T),
    max1: *@Vector(N, T),
    min2: *@Vector(N, T),
    max2: *@Vector(N, T),
    min3: *@Vector(N, T),
    max3: *@Vector(N, T),
) void {
    const V = @Vector(N, T);
    const a0 = loadV(V, p + 0 * N);
    const b0 = loadV(V, p + 4 * N);
    min0.* = @min(min0.*, @min(a0, b0));
    max0.* = @max(max0.*, @max(a0, b0));
    const a1 = loadV(V, p + 1 * N);
    const b1 = loadV(V, p + 5 * N);
    min1.* = @min(min1.*, @min(a1, b1));
    max1.* = @max(max1.*, @max(a1, b1));
    const a2 = loadV(V, p + 2 * N);
    const b2 = loadV(V, p + 6 * N);
    min2.* = @min(min2.*, @min(a2, b2));
    max2.* = @max(max2.*, @max(a2, b2));
    const a3 = loadV(V, p + 3 * N);
    const b3 = loadV(V, p + 7 * N);
    min3.* = @min(min3.*, @min(a3, b3));
    max3.* = @max(max3.*, @max(a3, b3));
}

inline fn avx2MinMaxNarrow(comptime T: type, ptr: [*]const T, len: usize, min_out: *T, max_out: *T) void {
    const N: usize = 32 / @sizeOf(T);
    const Nh: usize = 16 / @sizeOf(T);
    const V = @Vector(N, T);
    const Vh = @Vector(Nh, T);

    if (len < 4) {
        tiny3(T, ptr, len, min_out, max_out);
        return;
    }
    if (len <= N) {
        if (len >= Nh) {
            const a = loadV(Vh, ptr);
            const b = loadV(Vh, ptr + len - Nh);
            reduce128(T, @min(a, b), @max(a, b), min_out, max_out);
            return;
        }
        shortSub128(T, ptr, len, min_out, max_out);
        return;
    }
    if (len <= 2 * N) {
        const a = loadV(V, ptr);
        const b = loadV(V, ptr + len - N);
        reduce256(T, @min(a, b), @max(a, b), min_out, max_out);
        return;
    }
    if (len <= 4 * N) {
        const a = loadV(V, ptr);
        const b = loadV(V, ptr + N);
        const c = loadV(V, ptr + len - 2 * N);
        const d = loadV(V, ptr + len - N);
        reduce256(T, @min(@min(a, b), @min(c, d)), @max(@max(a, b), @max(c, d)), min_out, max_out);
        return;
    }
    if (len <= 8 * N) {
        const a0 = loadV(V, ptr);
        const a1 = loadV(V, ptr + N);
        const a2 = loadV(V, ptr + 2 * N);
        const a3 = loadV(V, ptr + 3 * N);
        const lo01 = @min(a0, a1);
        const hi01 = @max(a0, a1);
        const lo23 = @min(a2, a3);
        const hi23 = @max(a2, a3);
        if (len <= 5 * N) {
            const tail = loadV(V, ptr + len - N);
            reduce256(T, @min(@min(lo01, lo23), tail), @max(@max(hi01, hi23), tail), min_out, max_out);
            return;
        }
        const b0 = loadV(V, ptr + len - 4 * N);
        const b1 = loadV(V, ptr + len - 3 * N);
        const b2 = loadV(V, ptr + len - 2 * N);
        const b3 = loadV(V, ptr + len - N);
        reduce256(
            T,
            @min(@min(lo01, lo23), @min(@min(b0, b1), @min(b2, b3))),
            @max(@max(hi01, hi23), @max(@max(b0, b1), @max(b2, b3))),
            min_out,
            max_out,
        );
        return;
    }

    // Bulk path (len > 8*N): 4-acc pairwise 256B/iter loop (power-of-two stride -> zero mulxq).
    const init_a0 = loadV(V, ptr + 0 * N);
    const init_b0 = loadV(V, ptr + 4 * N);
    var min0 = @min(init_a0, init_b0);
    var max0 = @max(init_a0, init_b0);
    const init_a1 = loadV(V, ptr + 1 * N);
    const init_b1 = loadV(V, ptr + 5 * N);
    var min1 = @min(init_a1, init_b1);
    var max1 = @max(init_a1, init_b1);
    const init_a2 = loadV(V, ptr + 2 * N);
    const init_b2 = loadV(V, ptr + 6 * N);
    var min2 = @min(init_a2, init_b2);
    var max2 = @max(init_a2, init_b2);
    const init_a3 = loadV(V, ptr + 3 * N);
    const init_b3 = loadV(V, ptr + 7 * N);
    var min3 = @min(init_a3, init_b3);
    var max3 = @max(init_a3, init_b3);
    var p = ptr + 8 * N;
    var rem = len - 8 * N;

    if (rem >= 8 * N) {
        // For L2-sized inputs (>= 32 KiB), issue strictly in-bounds prefetches 512B ahead.
        if (rem >= 32768 / @sizeOf(T)) {
            @branchHint(.unlikely);
            while (rem >= 24 * N) : ({
                p += 8 * N;
                rem -= 8 * N;
            }) {
                @prefetch(p + 16 * N, .{ .rw = .read, .locality = 3, .cache = .data });
                @prefetch(p + 18 * N, .{ .rw = .read, .locality = 3, .cache = .data });
                @prefetch(p + 20 * N, .{ .rw = .read, .locality = 3, .cache = .data });
                @prefetch(p + 22 * N, .{ .rw = .read, .locality = 3, .cache = .data });
                stepPairwise4x2(T, N, p, &min0, &max0, &min1, &max1, &min2, &max2, &min3, &max3);
            }
        }
        while (rem >= 8 * N) : ({
            p += 8 * N;
            rem -= 8 * N;
        }) {
            stepPairwise4x2(T, N, p, &min0, &max0, &min1, &max1, &min2, &max2, &min3, &max3);
        }
    }
    // Straight-line tail (0 <= rem < 8*N): zero tail loop, zero auto-unroll bloat.
    if (rem != 0) {
        if (rem > 4 * N) {
            const a0 = loadV(V, p);
            min0 = @min(min0, a0);
            max0 = @max(max0, a0);
            const a1 = loadV(V, p + N);
            min1 = @min(min1, a1);
            max1 = @max(max1, a1);
            const a2 = loadV(V, p + 2 * N);
            min2 = @min(min2, a2);
            max2 = @max(max2, a2);
            const a3 = loadV(V, p + 3 * N);
            min3 = @min(min3, a3);
            max3 = @max(max3, a3);
            p += 4 * N;
            rem -= 4 * N;
        }
        if (rem > 2 * N) {
            const v0 = loadV(V, p);
            min0 = @min(min0, v0);
            max0 = @max(max0, v0);
            const v1 = loadV(V, p + N);
            min1 = @min(min1, v1);
            max1 = @max(max1, v1);
            p += 2 * N;
            rem -= 2 * N;
        }
        if (rem > N) {
            const v2 = loadV(V, p);
            min2 = @min(min2, v2);
            max2 = @max(max2, v2);
        }
        const v3 = loadV(V, ptr + len - N);
        min3 = @min(min3, v3);
        max3 = @max(max3, v3);
    }
    reduce256(T, @min(@min(min0, min1), @min(min2, min3)), @max(@max(max0, max1), @max(max2, max3)), min_out, max_out);
}

// ============================================================================
// 8/16/32-bit SSE2 (baseline) & SSE4.1 (v2)
// ============================================================================

inline fn sseMinMaxNarrow(comptime T: type, ptr: [*]const T, len: usize, min_out: *T, max_out: *T) void {
    const N: usize = 16 / @sizeOf(T);
    const need_bias = comptime (!has_sse41 and (T == i8 or T == u16 or T == u32));
    const WorkT = if (!need_bias) T else switch (T) {
        i8 => u8,
        u16 => i16,
        u32 => i32,
        else => unreachable,
    };
    const U = @Int(.unsigned, @bitSizeOf(T));
    const SIGN: U = @as(U, 1) << (@bitSizeOf(T) - 1);
    const V = @Vector(N, WorkT);
    const VU = @Vector(N, U);

    const Ops = struct {
        inline fn load(q: [*]const T) V {
            if (comptime !need_bias) return loadV(V, q);
            const raw: VU = @bitCast(loadV(@Vector(N, T), q));
            return @bitCast(raw ^ @as(VU, @splat(SIGN)));
        }
        inline fn unbias(v: WorkT) T {
            if (comptime !need_bias) return v;
            return @bitCast(@as(U, @bitCast(v)) ^ SIGN);
        }
        inline fn finish(lo: V, hi: V, lo_out: *T, hi_out: *T) void {
            lo_out.* = unbias(@reduce(.Min, lo));
            hi_out.* = unbias(@reduce(.Max, hi));
        }
    };

    if (len < 4) {
        tiny3(T, ptr, len, min_out, max_out);
        return;
    }
    if (len < N) {
        if (comptime has_sse41 and @sizeOf(T) <= 2) {
            shortSub128(T, ptr, len, min_out, max_out);
            return;
        }
        var lo = ptr[0];
        var hi = lo;
        for (1..len) |i| {
            lo = @min(lo, ptr[i]);
            hi = @max(hi, ptr[i]);
        }
        min_out.* = lo;
        max_out.* = hi;
        return;
    }
    if (len <= 2 * N) {
        const a = Ops.load(ptr);
        const b = Ops.load(ptr + len - N);
        Ops.finish(@min(a, b), @max(a, b), min_out, max_out);
        return;
    }
    if (len <= 4 * N) {
        const a = Ops.load(ptr);
        const b = Ops.load(ptr + N);
        const c = Ops.load(ptr + len - 2 * N);
        const d = Ops.load(ptr + len - N);
        Ops.finish(@min(@min(a, b), @min(c, d)), @max(@max(a, b), @max(c, d)), min_out, max_out);
        return;
    }
    if (comptime !has_sse41 and (T == i32 or T == u32)) {
        const init0 = pairBit(V, Ops.load(ptr), Ops.load(ptr + 4));
        const init1 = pairBit(V, Ops.load(ptr + 8), Ops.load(ptr + 12));
        var min0 = init0.lo;
        var max0 = init0.hi;
        var min1 = init1.lo;
        var max1 = init1.hi;
        var p = ptr + 16;
        const end = ptr + (len & ~@as(usize, 15));
        while (p != end) : (p += 16) {
            const p0 = pairBit(V, Ops.load(p), Ops.load(p + 4));
            const p1 = pairBit(V, Ops.load(p + 8), Ops.load(p + 12));
            min0 = @min(min0, p0.lo);
            max0 = @max(max0, p0.hi);
            min1 = @min(min1, p1.lo);
            max1 = @max(max1, p1.hi);
        }
        const rem = len & 15;
        if (rem != 0) {
            var r = rem;
            if (r > 8) {
                const p0 = pairBit(V, Ops.load(p), Ops.load(p + 4));
                min0 = @min(min0, p0.lo);
                max0 = @max(max0, p0.hi);
                p += 8;
                r -= 8;
            }
            if (r > 4) {
                const p1 = pairBit(V, Ops.load(p), Ops.load(ptr + len - 4));
                min1 = @min(min1, p1.lo);
                max1 = @max(max1, p1.hi);
            } else {
                const v = Ops.load(ptr + len - 4);
                min1 = @min(min1, v);
                max1 = @max(max1, v);
            }
        }
        Ops.finish(@min(min0, min1), @max(max0, max1), min_out, max_out);
        return;
    }
    var min0 = Ops.load(ptr);
    var max0 = min0;
    var min1 = Ops.load(ptr + N);
    var max1 = min1;
    var min2 = Ops.load(ptr + 2 * N);
    var max2 = min2;
    var p = ptr + 3 * N;
    var rem = len - 3 * N;
    while (rem >= 3 * N) : ({
        p += 3 * N;
        rem -= 3 * N;
    }) {
        const v0 = Ops.load(p);
        min0 = @min(min0, v0);
        max0 = @max(max0, v0);
        const v1 = Ops.load(p + N);
        min1 = @min(min1, v1);
        max1 = @max(max1, v1);
        const v2 = Ops.load(p + 2 * N);
        min2 = @min(min2, v2);
        max2 = @max(max2, v2);
    }
    if (rem > N) {
        const v0 = Ops.load(p);
        min0 = @min(min0, v0);
        max0 = @max(max0, v0);
        if (rem > 2 * N) {
            const v1 = Ops.load(p + N);
            min1 = @min(min1, v1);
            max1 = @max(max1, v1);
        }
    }
    if (rem != 0) {
        const v2 = Ops.load(ptr + len - N);
        min2 = @min(min2, v2);
        max2 = @max(max2, v2);
    }
    Ops.finish(@min(@min(min0, min1), min2), @max(@max(max0, max1), max2), min_out, max_out);
}
