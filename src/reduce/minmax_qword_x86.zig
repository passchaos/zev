//! 64-bit integer extrema (AVX2 / SSE4.2 / SSE2) and shared short/shuffle reduction helpers.
const std = @import("std");
const builtin = @import("builtin");

pub const has_neon = builtin.cpu.arch == .aarch64 and builtin.cpu.arch.endian() == .little and
    builtin.zig_backend == .stage2_llvm and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
pub const has_sse2 = (builtin.cpu.arch == .x86_64 and
    builtin.zig_backend == .stage2_llvm and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse2)) or has_neon;
pub const has_sse41 = (builtin.cpu.arch == .x86_64 and has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_1)) or has_neon;
pub const has_sse42 = (builtin.cpu.arch == .x86_64 and has_sse41 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2)) or has_neon;
pub const has_avx2 = builtin.cpu.arch == .x86_64 and has_sse42 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

const V4i64 = @Vector(4, i64);
const V4u64 = @Vector(4, u64);
const V2i64 = @Vector(2, i64);
const V2u64 = @Vector(2, u64);
const SIGN64: u64 = @as(u64, 1) << 63;

pub inline fn loadV(comptime V: type, ptr: [*]const @typeInfo(V).vector.child) V {
    return @as(*align(1) const V, @ptrCast(ptr)).*;
}

pub inline fn minMax64(comptime T: type, ptr: [*]const T, len: usize, min_out: *T, max_out: *T) void {
    if (comptime has_avx2) {
        avx2MinMax64(T, ptr, len, min_out, max_out);
    } else if (comptime has_sse42) {
        sse42MinMax64(T, ptr, len, min_out, max_out);
    } else {
        scalarMinMax64(T, ptr, len, min_out, max_out);
    }
}

// ============================================================================
// Scalar tiny helpers
// ============================================================================

pub inline fn tiny3(comptime T: type, ptr: [*]const T, len: usize, min_out: *T, max_out: *T) void {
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

pub inline fn pairBit(comptime V: type, a: V, b: V) struct { lo: V, hi: V } {
    const Child = @typeInfo(V).vector.child;
    const m = @select(Child, a > b, @as(V, @splat(-1)), @as(V, @splat(0)));
    const d = (a ^ b) & m;
    return .{ .lo = a ^ d, .hi = b ^ d };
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

pub inline fn shufReduce8(comptime W: type, lo_v: @Vector(8, W), hi_v: @Vector(8, W)) struct { min: W, max: W } {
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
pub inline fn shortSub128(comptime T: type, ptr: [*]const T, len: usize, min_out: *T, max_out: *T) void {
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

pub inline fn reduce128(comptime T: type, lo: @Vector(16 / @sizeOf(T), T), hi: @Vector(16 / @sizeOf(T), T), min_out: *T, max_out: *T) void {
    if (comptime T == i16 or T == u16) {
        const r = shufReduce8(T, lo, hi);
        min_out.* = r.min;
        max_out.* = r.max;
        return;
    }
    min_out.* = @reduce(.Min, lo);
    max_out.* = @reduce(.Max, hi);
}

pub inline fn reduce256(comptime T: type, lo: @Vector(32 / @sizeOf(T), T), hi: @Vector(32 / @sizeOf(T), T), min_out: *T, max_out: *T) void {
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
