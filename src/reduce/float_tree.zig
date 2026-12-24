const std = @import("std");
const builtin = @import("builtin");

const llvm_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const has_sse2 = llvm_x86 and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse) and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
const has_avx = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx);

const F32x2 = @Vector(2, f32);
const F32x4 = @Vector(4, f32);
const F32x8 = @Vector(8, f32);
const F64x2 = @Vector(2, f64);
const F64x4 = @Vector(4, f64);

/// Exact adjacent-pair tree sum with no heap allocation and no recursion.
/// Uses an iterative binary-counter carry stack over power-of-two SIMD chunks:
/// every addition executes in the exact same binary tree order as `floatTree`,
/// preserving every IEEE-754 bit (including -0.0, +0.0, subnormals, and +-inf).
/// Caller handles empty and tiny (len <= 8) slices before entering this frame.
pub fn sum(comptime T: type, src: []const T) T {
    @setFloatMode(.strict);
    comptime std.debug.assert(T == f32 or T == f64);
    std.debug.assert(src.len > 0);
    if (comptime has_avx) {
        return if (T == f32) sumF32Avx(src) else sumF64Avx(src);
    }
    if (comptime has_sse2) {
        return if (T == f32) sumF32Sse2(src) else sumF64Sse2(src);
    }
    return sumPortable(T, src);
}

/// Exact 8-element adjacent-pair tree leaf using low-latency shuffle+add
/// (avoids slow multi-uop vhaddps/vhaddpd on Intel E-cores while staying 100% bit-exact).
pub inline fn reduce8(comptime T: type, src: []const T) T {
    @setFloatMode(.strict);
    if (comptime has_avx) {
        if (T == f32) {
            const a: F32x4 = src[0..4].*;
            const b: F32x4 = src[4..8].*;
            const r1 = vshufps128(a, b, "0x88") + vshufps128(a, b, "0xdd");
            const r2 = vshufps128(r1, r1, "0x88") + vshufps128(r1, r1, "0xdd");
            return r2[0] + r2[1];
        } else {
            const p01 = pairAddF64Avx(src[0..4].*, src[4..8].*);
            const lo: F64x2 = @shuffle(f64, p01, undefined, [2]i32{ 0, 1 });
            const hi: F64x2 = @shuffle(f64, p01, undefined, [2]i32{ 2, 3 });
            const s2 = lo + hi;
            return s2[0] + s2[1];
        }
    }
    const left = (src[0] + src[1]) + (src[2] + src[3]);
    const right = (src[4] + src[5]) + (src[6] + src[7]);
    return left + right;
}

inline fn vshufps128(a: F32x4, b: F32x4, comptime imm: []const u8) F32x4 {
    return asm ("vshufps $" ++ imm ++ ", %[b], %[a], %[dst]"
        : [dst] "=x" (-> F32x4),
        : [a] "x" (a),
          [b] "x" (b),
    );
}

// ---------------------------------------------------------------------------
// x86-64 AVX exact pairwise tree (f32: 256-elem chunks, f64: 64-elem chunks)
// Explicit vshufps/vshufpd prevents LLVM from shattering 256-bit vector loads
// into scalar/broadcast inserts when folding shuffles directly into loads.
// ---------------------------------------------------------------------------

inline fn vshufps256(a: F32x8, b: F32x8, comptime imm: []const u8) F32x8 {
    return asm ("vshufps $" ++ imm ++ ", %[b], %[a], %[dst]"
        : [dst] "=x" (-> F32x8),
        : [a] "x" (a),
          [b] "x" (b),
    );
}

inline fn vshufpd256(a: F64x4, b: F64x4, comptime imm: []const u8) F64x4 {
    return asm ("vshufpd $" ++ imm ++ ", %[b], %[a], %[dst]"
        : [dst] "=x" (-> F64x4),
        : [a] "x" (a),
          [b] "x" (b),
    );
}

// Pairwise adjacent sum within each 128-bit lane:
// [a0+a1, a2+a3, b0+b1, b2+b3 | a4+a5, a6+a7, b4+b5, b6+b7].
inline fn pairAddF32Avx(a: F32x8, b: F32x8) F32x8 {
    @setFloatMode(.strict);
    return vshufps256(a, b, "0x88") + vshufps256(a, b, "0xdd");
}

// Reduces 4 YMMs (32 f32) by two exact pairwise rounds into:
// q = [q0, q2, q4, q6 | q1, q3, q5, q7], where q_k = sum(4k..4k+3).
inline fn reduce4YmmF32ToQ(v0: F32x8, v1: F32x8, v2: F32x8, v3: F32x8) F32x8 {
    @setFloatMode(.strict);
    const p01 = pairAddF32Avx(v0, v1);
    const p23 = pairAddF32Avx(v2, v3);
    return pairAddF32Avx(p01, p23);
}

// Combines two Q vectors (64 f32) via cross-lane pair addition into exact
// natural order: [r0, r1, r2, r3 | r4, r5, r6, r7], where r_k = sum(8k..8k+7).
inline fn combineQToR(qa: F32x8, qb: F32x8) F32x8 {
    @setFloatMode(.strict);
    const even = @shuffle(f32, qa, qb, [8]i32{ 0, 1, 2, 3, -1, -2, -3, -4 });
    const odd = @shuffle(f32, qa, qb, [8]i32{ 4, 5, 6, 7, -5, -6, -7, -8 });
    return even + odd;
}

inline fn reduce64F32ToYmmAvx(ptr: [*]const f32) F32x8 {
    @setFloatMode(.strict);
    const qa = reduce4YmmF32ToQ(ptr[0..8].*, ptr[8..16].*, ptr[16..24].*, ptr[24..32].*);
    const qb = reduce4YmmF32ToQ(ptr[32..40].*, ptr[40..48].*, ptr[48..56].*, ptr[56..64].*);
    return combineQToR(qa, qb);
}

inline fn reduceQToScalarF32(q: F32x8) f32 {
    @setFloatMode(.strict);
    const lo: F32x4 = @shuffle(f32, q, undefined, [4]i32{ 0, 1, 2, 3 });
    const hi: F32x4 = @shuffle(f32, q, undefined, [4]i32{ 4, 5, 6, 7 });
    const s4 = lo + hi; // [r0, r1, r2, r3] in exact natural order
    return (s4[0] + s4[1]) + (s4[2] + s4[3]);
}

inline fn reduce8F32Vec(v: F32x8) f32 {
    @setFloatMode(.strict);
    const lo: F32x4 = @shuffle(f32, v, undefined, [4]i32{ 0, 1, 2, 3 });
    const hi: F32x4 = @shuffle(f32, v, undefined, [4]i32{ 4, 5, 6, 7 });
    const even = @shuffle(f32, lo, hi, [4]i32{ 0, 2, -1, -3 });
    const odd = @shuffle(f32, lo, hi, [4]i32{ 1, 3, -2, -4 });
    const s4 = even + odd; // [v0+v1, v2+v3, v4+v5, v6+v7]
    return (s4[0] + s4[1]) + (s4[2] + s4[3]);
}

inline fn reduce16F32Avx(ptr: [*]const f32) f32 {
    @setFloatMode(.strict);
    const p01 = pairAddF32Avx(ptr[0..8].*, ptr[8..16].*); // [s0, s1, s4, s5 | s2, s3, s6, s7]
    const lo: F32x4 = @shuffle(f32, p01, undefined, [4]i32{ 0, 1, 2, 3 });
    const hi: F32x4 = @shuffle(f32, p01, undefined, [4]i32{ 4, 5, 6, 7 });
    const q_lo = @shuffle(f32, lo, undefined, [2]i32{ 0, 2 }) + @shuffle(f32, lo, undefined, [2]i32{ 1, 3 });
    const q_hi = @shuffle(f32, hi, undefined, [2]i32{ 0, 2 }) + @shuffle(f32, hi, undefined, [2]i32{ 1, 3 });
    const r2 = q_lo + q_hi; // [q0+q1, q2+q3]
    return r2[0] + r2[1];
}

inline fn pushChunk(comptime T: type, stack: *[64]T, sp: *usize, chunks: *usize, chunk_sum: T) void {
    @setFloatMode(.strict);
    var acc = chunk_sum;
    chunks.* += 1;
    // Shift off trailing zeros instead of @ctz so baseline/v2 never emit BMI1 TZCNT
    // and LLVM avoids u7 counter masking.
    var c = chunks.*;
    while ((c & 1) == 0) : (c >>= 1) {
        sp.* -= 1;
        acc = stack[sp.*] + acc;
    }
    stack[sp.*] = acc;
    sp.* += 1;
}

inline fn foldStack(comptime T: type, stack: *const [64]T, sp_init: usize) T {
    @setFloatMode(.strict);
    var sp = sp_init - 1;
    var acc = stack[sp];
    while (sp > 0) {
        sp -= 1;
        acc = stack[sp] + acc;
    }
    return acc;
}

fn sumF32Avx(src: []const f32) f32 {
    @setFloatMode(.strict);
    var stack: [64]f32 = undefined;
    var sp: usize = 0;
    var offset: usize = 0;
    var chunks: usize = 0;

    while (src.len - offset >= 256) : (offset += 256) {
        const p = src.ptr + offset;
        const r0 = reduce64F32ToYmmAvx(p);
        const r1 = reduce64F32ToYmmAvx(p + 64);
        const r2 = reduce64F32ToYmmAvx(p + 128);
        const r3 = reduce64F32ToYmmAvx(p + 192);
        pushChunk(f32, &stack, &sp, &chunks, reduceQToScalarF32(reduce4YmmF32ToQ(r0, r1, r2, r3)));
    }

    const rem = src.len - offset;
    if (rem & 128 != 0) {
        const p = src.ptr + offset;
        const r0 = reduce64F32ToYmmAvx(p);
        const r1 = reduce64F32ToYmmAvx(p + 64);
        const p01 = pairAddF32Avx(r0, r1);
        const lo: F32x4 = @shuffle(f32, p01, undefined, [4]i32{ 0, 1, 2, 3 });
        const hi: F32x4 = @shuffle(f32, p01, undefined, [4]i32{ 4, 5, 6, 7 });
        const q_lo = @shuffle(f32, lo, undefined, [2]i32{ 0, 2 }) + @shuffle(f32, lo, undefined, [2]i32{ 1, 3 });
        const q_hi = @shuffle(f32, hi, undefined, [2]i32{ 0, 2 }) + @shuffle(f32, hi, undefined, [2]i32{ 1, 3 });
        const r2 = q_lo + q_hi;
        stack[sp] = r2[0] + r2[1];
        sp += 1;
        offset += 128;
    }
    if (rem & 64 != 0) {
        stack[sp] = reduce8F32Vec(reduce64F32ToYmmAvx(src.ptr + offset));
        sp += 1;
        offset += 64;
    }
    if (rem & 32 != 0) {
        const p = src.ptr + offset;
        stack[sp] = reduceQToScalarF32(reduce4YmmF32ToQ(p[0..8].*, p[8..16].*, p[16..24].*, p[24..32].*));
        sp += 1;
        offset += 32;
    }
    if (rem & 16 != 0) {
        stack[sp] = reduce16F32Avx(src.ptr + offset);
        sp += 1;
        offset += 16;
    }
    if (rem & 8 != 0) {
        stack[sp] = reduce8F32Vec((src.ptr + offset)[0..8].*);
        sp += 1;
        offset += 8;
    }
    if (rem & 4 != 0) {
        const p = src.ptr + offset;
        stack[sp] = (p[0] + p[1]) + (p[2] + p[3]);
        sp += 1;
        offset += 4;
    }
    if (rem & 2 != 0) {
        stack[sp] = src[offset] + src[offset + 1];
        sp += 1;
        offset += 2;
    }
    if (rem & 1 != 0) {
        stack[sp] = src[offset];
        sp += 1;
    }
    return foldStack(f32, &stack, sp);
}

// Pairwise adjacent sum for f64 within each 128-bit lane:
// [a0+a1, b0+b1 | a2+a3, b2+b3] = [s0, s2 | s1, s3].
inline fn pairAddF64Avx(a: F64x4, b: F64x4) F64x4 {
    @setFloatMode(.strict);
    return vshufpd256(a, b, "0x0") + vshufpd256(a, b, "0xf");
}

// Combines p01 = [s0, s2 | s1, s3] and p23 = [s4, s6 | s5, s7] into
// exact natural order [q0, q1 | q2, q3].
inline fn combineF64Q(p01: F64x4, p23: F64x4) F64x4 {
    @setFloatMode(.strict);
    const even = @shuffle(f64, p01, p23, [4]i32{ 0, 1, -1, -2 });
    const odd = @shuffle(f64, p01, p23, [4]i32{ 2, 3, -3, -4 });
    return even + odd;
}

inline fn reduce16F64ToYmmAvx(ptr: [*]const f64) F64x4 {
    @setFloatMode(.strict);
    const p01 = pairAddF64Avx(ptr[0..4].*, ptr[4..8].*);
    const p23 = pairAddF64Avx(ptr[8..12].*, ptr[12..16].*);
    return combineF64Q(p01, p23);
}

inline fn reduce4F64Vec(v: F64x4) f64 {
    @setFloatMode(.strict);
    return (v[0] + v[1]) + (v[2] + v[3]);
}

fn sumF64Avx(src: []const f64) f64 {
    @setFloatMode(.strict);
    var stack: [64]f64 = undefined;
    var sp: usize = 0;
    var offset: usize = 0;
    var chunks: usize = 0;

    while (src.len - offset >= 64) : (offset += 64) {
        const p = src.ptr + offset;
        const q0 = reduce16F64ToYmmAvx(p);
        const q1 = reduce16F64ToYmmAvx(p + 16);
        const q2 = reduce16F64ToYmmAvx(p + 32);
        const q3 = reduce16F64ToYmmAvx(p + 48);
        const s4 = combineF64Q(pairAddF64Avx(q0, q1), pairAddF64Avx(q2, q3));
        pushChunk(f64, &stack, &sp, &chunks, reduce4F64Vec(s4));
    }

    const rem = src.len - offset;
    if (rem & 32 != 0) {
        const p = src.ptr + offset;
        const q0 = reduce16F64ToYmmAvx(p);
        const q1 = reduce16F64ToYmmAvx(p + 16);
        const p01 = pairAddF64Avx(q0, q1);
        const lo: F64x2 = @shuffle(f64, p01, undefined, [2]i32{ 0, 1 });
        const hi: F64x2 = @shuffle(f64, p01, undefined, [2]i32{ 2, 3 });
        const s2 = lo + hi;
        stack[sp] = s2[0] + s2[1];
        sp += 1;
        offset += 32;
    }
    if (rem & 16 != 0) {
        stack[sp] = reduce4F64Vec(reduce16F64ToYmmAvx(src.ptr + offset));
        sp += 1;
        offset += 16;
    }
    if (rem & 8 != 0) {
        const p = src.ptr + offset;
        const p01 = pairAddF64Avx(p[0..4].*, p[4..8].*);
        const lo: F64x2 = @shuffle(f64, p01, undefined, [2]i32{ 0, 1 });
        const hi: F64x2 = @shuffle(f64, p01, undefined, [2]i32{ 2, 3 });
        const s2 = lo + hi;
        stack[sp] = s2[0] + s2[1];
        sp += 1;
        offset += 8;
    }
    if (rem & 4 != 0) {
        const p = src.ptr + offset;
        stack[sp] = (p[0] + p[1]) + (p[2] + p[3]);
        sp += 1;
        offset += 4;
    }
    if (rem & 2 != 0) {
        stack[sp] = src[offset] + src[offset + 1];
        sp += 1;
        offset += 2;
    }
    if (rem & 1 != 0) {
        stack[sp] = src[offset];
        sp += 1;
    }
    return foldStack(f64, &stack, sp);
}

// ---------------------------------------------------------------------------
// x86-64 SSE2 exact pairwise tree (baseline and x86_64_v2; pure SSE/SSE2)
// 128-bit shufps/shufpd preserves natural element order at every level.
// ---------------------------------------------------------------------------

inline fn shufps128(a: F32x4, b: F32x4, comptime imm: []const u8) F32x4 {
    var res = a;
    asm ("shufps $" ++ imm ++ ", %[b], %[res]"
        : [res] "+x" (res),
        : [b] "x" (b),
    );
    return res;
}

inline fn shufpd128(a: F64x2, b: F64x2, comptime imm: []const u8) F64x2 {
    var res = a;
    asm ("shufpd $" ++ imm ++ ", %[b], %[res]"
        : [res] "+x" (res),
        : [b] "x" (b),
    );
    return res;
}

inline fn pairAddF32Sse2(a: F32x4, b: F32x4) F32x4 {
    @setFloatMode(.strict);
    return shufps128(a, b, "0x88") + shufps128(a, b, "0xdd");
}

inline fn reduce16F32ToXmmSse2(ptr: [*]const f32) F32x4 {
    @setFloatMode(.strict);
    const p01 = pairAddF32Sse2(ptr[0..4].*, ptr[4..8].*);
    const p23 = pairAddF32Sse2(ptr[8..12].*, ptr[12..16].*);
    return pairAddF32Sse2(p01, p23);
}

inline fn reduce4F32Xmm(v: F32x4) f32 {
    @setFloatMode(.strict);
    return (v[0] + v[1]) + (v[2] + v[3]);
}

fn sumF32Sse2(src: []const f32) f32 {
    @setFloatMode(.strict);
    var stack: [64]f32 = undefined;
    var sp: usize = 0;
    var offset: usize = 0;
    var chunks: usize = 0;

    while (src.len - offset >= 64) : (offset += 64) {
        const p = src.ptr + offset;
        const q0 = reduce16F32ToXmmSse2(p);
        const q1 = reduce16F32ToXmmSse2(p + 16);
        const q2 = reduce16F32ToXmmSse2(p + 32);
        const q3 = reduce16F32ToXmmSse2(p + 48);
        const r = pairAddF32Sse2(pairAddF32Sse2(q0, q1), pairAddF32Sse2(q2, q3));
        pushChunk(f32, &stack, &sp, &chunks, reduce4F32Xmm(r));
    }

    const rem = src.len - offset;
    if (rem & 32 != 0) {
        const p = src.ptr + offset;
        const q0 = reduce16F32ToXmmSse2(p);
        const q1 = reduce16F32ToXmmSse2(p + 16);
        stack[sp] = reduce4F32Xmm(pairAddF32Sse2(q0, q1));
        sp += 1;
        offset += 32;
    }
    if (rem & 16 != 0) {
        stack[sp] = reduce4F32Xmm(reduce16F32ToXmmSse2(src.ptr + offset));
        sp += 1;
        offset += 16;
    }
    if (rem & 8 != 0) {
        const p = src.ptr + offset;
        stack[sp] = reduce4F32Xmm(pairAddF32Sse2(p[0..4].*, p[4..8].*));
        sp += 1;
        offset += 8;
    }
    if (rem & 4 != 0) {
        const p = src.ptr + offset;
        stack[sp] = (p[0] + p[1]) + (p[2] + p[3]);
        sp += 1;
        offset += 4;
    }
    if (rem & 2 != 0) {
        stack[sp] = src[offset] + src[offset + 1];
        sp += 1;
        offset += 2;
    }
    if (rem & 1 != 0) {
        stack[sp] = src[offset];
        sp += 1;
    }
    return foldStack(f32, &stack, sp);
}

inline fn pairAddF64Sse2(a: F64x2, b: F64x2) F64x2 {
    @setFloatMode(.strict);
    return shufpd128(a, b, "0x0") + shufpd128(a, b, "0x3");
}

inline fn reduce8F64ToXmmSse2(ptr: [*]const f64) F64x2 {
    @setFloatMode(.strict);
    const p01 = pairAddF64Sse2(ptr[0..2].*, ptr[2..4].*);
    const p23 = pairAddF64Sse2(ptr[4..6].*, ptr[6..8].*);
    return pairAddF64Sse2(p01, p23);
}

fn sumF64Sse2(src: []const f64) f64 {
    @setFloatMode(.strict);
    var stack: [64]f64 = undefined;
    var sp: usize = 0;
    var offset: usize = 0;
    var chunks: usize = 0;

    while (src.len - offset >= 32) : (offset += 32) {
        const p = src.ptr + offset;
        const q0 = reduce8F64ToXmmSse2(p);
        const q1 = reduce8F64ToXmmSse2(p + 8);
        const q2 = reduce8F64ToXmmSse2(p + 16);
        const q3 = reduce8F64ToXmmSse2(p + 24);
        const r = pairAddF64Sse2(pairAddF64Sse2(q0, q1), pairAddF64Sse2(q2, q3));
        pushChunk(f64, &stack, &sp, &chunks, r[0] + r[1]);
    }

    const rem = src.len - offset;
    if (rem & 16 != 0) {
        const p = src.ptr + offset;
        const r = pairAddF64Sse2(reduce8F64ToXmmSse2(p), reduce8F64ToXmmSse2(p + 8));
        stack[sp] = r[0] + r[1];
        sp += 1;
        offset += 16;
    }
    if (rem & 8 != 0) {
        const r = reduce8F64ToXmmSse2(src.ptr + offset);
        stack[sp] = r[0] + r[1];
        sp += 1;
        offset += 8;
    }
    if (rem & 4 != 0) {
        const p = src.ptr + offset;
        stack[sp] = (p[0] + p[1]) + (p[2] + p[3]);
        sp += 1;
        offset += 4;
    }
    if (rem & 2 != 0) {
        stack[sp] = src[offset] + src[offset + 1];
        sp += 1;
        offset += 2;
    }
    if (rem & 1 != 0) {
        stack[sp] = src[offset];
        sp += 1;
    }
    return foldStack(f64, &stack, sp);
}

// ---------------------------------------------------------------------------
// Portable SIMD exact pairwise tree (aarch64, riscv64, wasm32, non-LLVM)
// ---------------------------------------------------------------------------

inline fn pairAddPortable(comptime T: type, comptime W: usize, a: @Vector(W, T), b: @Vector(W, T)) @Vector(W, T) {
    @setFloatMode(.strict);
    const even_mask = comptime blk: {
        var m: [W]i32 = undefined;
        for (0..W / 2) |i| {
            m[i] = @intCast(2 * i);
            m[W / 2 + i] = -@as(i32, @intCast(2 * i)) - 1;
        }
        break :blk m;
    };
    const odd_mask = comptime blk: {
        var m: [W]i32 = undefined;
        for (0..W / 2) |i| {
            m[i] = @intCast(2 * i + 1);
            m[W / 2 + i] = -@as(i32, @intCast(2 * i + 1)) - 1;
        }
        break :blk m;
    };
    return @shuffle(T, a, b, even_mask) + @shuffle(T, a, b, odd_mask);
}

inline fn reduce4Portable(comptime T: type, ptr: [*]const T) T {
    @setFloatMode(.strict);
    return (ptr[0] + ptr[1]) + (ptr[2] + ptr[3]);
}

inline fn reduce8Portable(comptime T: type, ptr: [*]const T) T {
    @setFloatMode(.strict);
    return reduce4Portable(T, ptr) + reduce4Portable(T, ptr + 4);
}

fn sumPortable(comptime T: type, src: []const T) T {
    @setFloatMode(.strict);
    const W: usize = if (T == f32) 4 else 2;
    const V = @Vector(W, T);
    const chunk: usize = 4 * W; // 16 for f32, 8 for f64
    var stack: [64]T = undefined;
    var sp: usize = 0;
    var offset: usize = 0;
    var chunks: usize = 0;

    while (src.len - offset >= chunk) : (offset += chunk) {
        const p = src.ptr + offset;
        const p01 = pairAddPortable(T, W, @as(V, p[0..W].*), @as(V, p[W .. 2 * W].*));
        const p23 = pairAddPortable(T, W, @as(V, p[2 * W .. 3 * W].*), @as(V, p[3 * W .. 4 * W].*));
        const q = pairAddPortable(T, W, p01, p23);
        const s: T = if (W == 4) (q[0] + q[1]) + (q[2] + q[3]) else q[0] + q[1];
        pushChunk(T, &stack, &sp, &chunks, s);
    }

    const rem = src.len - offset;
    if (T == f32 and (rem & 8 != 0)) {
        stack[sp] = reduce8Portable(T, src.ptr + offset);
        sp += 1;
        offset += 8;
    }
    if (rem & 4 != 0) {
        stack[sp] = reduce4Portable(T, src.ptr + offset);
        sp += 1;
        offset += 4;
    }
    if (rem & 2 != 0) {
        stack[sp] = src[offset] + src[offset + 1];
        sp += 1;
        offset += 2;
    }
    if (rem & 1 != 0) {
        stack[sp] = src[offset];
        sp += 1;
    }
    return foldStack(T, &stack, sp);
}
