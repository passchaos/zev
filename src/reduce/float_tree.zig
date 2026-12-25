const std = @import("std");
const builtin = @import("builtin");

const llvm_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const has_sse2 = llvm_x86 and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse) and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
const has_avx = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx);

const F32x4 = @Vector(4, f32);
const F32x8 = @Vector(8, f32);
const F64x2 = @Vector(2, f64);
const F64x4 = @Vector(4, f64);

/// Exact adjacent-pair tree sum with no heap allocation and no recursion.
/// - `0 <= src.len <= 8`: zero-stack, zero-branch-table inline register tree.
/// - `9 <= src.len < chunk`: zero-stack right-to-left register bit-folding (`foldRem*`).
/// - `src.len >= chunk`: iterative binary-counter carry stack (`sumChunkedLong`) + register remainder fold.
pub inline fn sumInline(comptime T: type, src: []const T) T {
    @setFloatMode(.strict);
    comptime std.debug.assert(T == f32 or T == f64);
    if (src.len > 8) {
        if (comptime has_avx) {
            if (T == f32) {
                if (src.len >= 256) return sumChunkedLong(f32, 8, reduce256F32Avx, foldRem256F32Avx, src);
                return foldRem256F32Avx(src.ptr + src.len, src.len);
            } else {
                if (src.len >= 64) return sumChunkedLong(f64, 6, reduce64F64Avx, foldRem64F64Avx, src);
                return foldRem64F64Avx(src.ptr + src.len, src.len);
            }
        }
        if (comptime has_sse2) {
            if (T == f32) {
                if (src.len >= 64) return sumChunkedLong(f32, 6, reduce64F32Sse2, foldRem64F32Sse2, src);
                return foldRem64F32Sse2(src.ptr + src.len, src.len);
            } else {
                if (src.len >= 64) return sumChunkedLong(f64, 6, reduce64F64Sse2, foldRem64F64Sse2, src);
                return foldRem64F64Sse2(src.ptr + src.len, src.len);
            }
        }
        return sumPortable(T, src);
    }
    return sumShort0To8(T, src.ptr, src.len);
}

inline fn sumShort0To8(comptime T: type, ptr: [*]const T, len: usize) T {
    @setFloatMode(.strict);
    if (len == 0) return 0;
    if (len == 1) return ptr[0];
    if (len == 8) return reduce8(T, ptr);
    if (len < 4) {
        const s01 = addPairAt(T, ptr, 0);
        return if (len == 3) s01 + ptr[2] else s01;
    }
    const b4 = reduce4(T, ptr);
    if (len == 4) return b4;
    if (len == 5) return b4 + ptr[4];
    const b2 = addPairAt(T, ptr, 4);
    return b4 + (if (len == 7) b2 + ptr[6] else b2);
}

inline fn addScalar(comptime T: type, a: T, b: T) T {
    @setFloatMode(.strict);
    if (comptime has_avx) {
        const op = if (T == f32) "s" else "d";
        return asm ("vadds" ++ op ++ " %[b], %[a], %[dst]"
            : [dst] "=x" (-> T),
            : [a] "x" (a),
              [b] "x" (b),
        );
    }
    if (comptime has_sse2) {
        const op = if (T == f32) "s" else "d";
        var res = a;
        asm ("adds" ++ op ++ " %[b], %[res]"
            : [res] "+x" (res),
            : [b] "x" (b),
        );
        return res;
    }
    return a + b;
}

fn comptimeDispStr(comptime byte_off: isize) []const u8 {
    comptime {
        if (byte_off == 0) return "";
        var buf: [24]u8 = undefined;
        var i: usize = 24;
        var mag: usize = if (byte_off < 0) @intCast(-byte_off) else @intCast(byte_off);
        while (mag > 0) : (mag /= 10) {
            i -= 1;
            buf[i] = @intCast('0' + (mag % 10));
        }
        if (byte_off < 0) {
            i -= 1;
            buf[i] = '-';
        }
        const final = buf[i..24].*;
        return &final;
    }
}

inline fn addPairAt(comptime T: type, ptr: [*]const T, comptime elem_off: isize) T {
    @setFloatMode(.strict);
    const b0 = comptime comptimeDispStr(elem_off * @sizeOf(T));
    const b1 = comptime comptimeDispStr((elem_off + 1) * @sizeOf(T));
    if (comptime has_avx) {
        const op = if (T == f32) "s" else "d";
        return asm ("vmovs" ++ op ++ " " ++ b0 ++ "(%[p]), %[dst]\n\tvadds" ++ op ++ " " ++ b1 ++ "(%[p]), %[dst], %[dst]"
            : [dst] "=x" (-> T),
            : [p] "r" (ptr),
        );
    }
    if (comptime has_sse2) {
        const op = if (T == f32) "s" else "d";
        return asm ("movs" ++ op ++ " " ++ b0 ++ "(%[p]), %[dst]\n\tadds" ++ op ++ " " ++ b1 ++ "(%[p]), %[dst]"
            : [dst] "=x" (-> T),
            : [p] "r" (ptr),
        );
    }
    const base: [*]const T = @ptrFromInt(@intFromPtr(ptr) +% @as(usize, @bitCast(elem_off * @sizeOf(T))));
    return base[0] + base[1];
}

inline fn addPairScalar(comptime T: type, ptr: [*]const T) T {
    @setFloatMode(.strict);
    return addPairAt(T, ptr, 0);
}

inline fn reduce4At(comptime T: type, ptr: [*]const T, comptime elem_off: isize) T {
    @setFloatMode(.strict);
    return addScalar(T, addPairAt(T, ptr, elem_off), addPairAt(T, ptr, elem_off + 2));
}

pub inline fn reduce4(comptime T: type, ptr: [*]const T) T {
    @setFloatMode(.strict);
    return reduce4At(T, ptr, 0);
}

inline fn reduce8At(comptime T: type, ptr: [*]const T, comptime elem_off: isize) T {
    @setFloatMode(.strict);
    if (comptime has_sse2) {
        if (T == f32) {
            const base: [*]const f32 = @ptrFromInt(@intFromPtr(ptr) +% @as(usize, @bitCast(elem_off * @sizeOf(f32))));
            return hsumF32x4(pairAddF32_128(base[0..4].*, base[4..8].*));
        } else if (comptime has_avx) {
            const base: [*]const f64 = @ptrFromInt(@intFromPtr(ptr) +% @as(usize, @bitCast(elem_off * @sizeOf(f64))));
            return hsumPairF64Avx(pairAddF64Avx(base[0..4].*, base[4..8].*));
        }
    }
    const p0 = addPairAt(T, ptr, elem_off + 0);
    const p1 = addPairAt(T, ptr, elem_off + 2);
    const p2 = addPairAt(T, ptr, elem_off + 4);
    const p3 = addPairAt(T, ptr, elem_off + 6);
    const q0 = addScalar(T, p0, p1);
    const q1 = addScalar(T, p2, p3);
    return addScalar(T, q0, q1);
}

/// Exact 8-element adjacent-pair tree leaf using low-latency shuffle+add
/// (avoids slow multi-uop vhaddps/vhaddpd on Intel P/E-cores while staying 100% bit-exact).
pub inline fn reduce8(comptime T: type, ptr: [*]const T) T {
    @setFloatMode(.strict);
    return reduce8At(T, ptr, 0);
}

// ---------------------------------------------------------------------------
// 128-bit & 256-bit shuffle primitives (prevent LLVM vhaddps/vhaddpd and
// scalar load shattering while respecting strict SSE2 / AVX ISA boundaries)
// ---------------------------------------------------------------------------

inline fn vshufps128(a: F32x4, b: F32x4, comptime imm: []const u8) F32x4 {
    return asm ("vshufps $" ++ imm ++ ", %[b], %[a], %[dst]"
        : [dst] "=x" (-> F32x4),
        : [a] "x" (a),
          [b] "x" (b),
    );
}

inline fn vshufpd128(a: F64x2, b: F64x2, comptime imm: []const u8) F64x2 {
    return asm ("vshufpd $" ++ imm ++ ", %[b], %[a], %[dst]"
        : [dst] "=x" (-> F64x2),
        : [a] "x" (a),
          [b] "x" (b),
    );
}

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

inline fn pairAddF32_128(a: F32x4, b: F32x4) F32x4 {
    @setFloatMode(.strict);
    if (comptime has_avx) {
        return vshufps128(a, b, "0x88") + vshufps128(a, b, "0xdd");
    } else {
        return shufps128(a, b, "0x88") + shufps128(a, b, "0xdd");
    }
}

inline fn pairAddF64_128(a: F64x2, b: F64x2) F64x2 {
    @setFloatMode(.strict);
    if (comptime has_avx) {
        return vshufpd128(a, b, "0x0") + vshufpd128(a, b, "0x3");
    } else {
        return shufpd128(a, b, "0x0") + shufpd128(a, b, "0x3");
    }
}

inline fn hsumF32x4(v: F32x4) f32 {
    @setFloatMode(.strict);
    const odd = if (comptime has_avx)
        vshufps128(v, v, "0xf5")
    else
        shufps128(v, v, "0xf5");
    const pairs = v + odd; // [v0+v1, *, v2+v3, *]
    const hi = if (comptime has_avx)
        vshufps128(pairs, pairs, "0xaa")
    else
        shufps128(pairs, pairs, "0xaa");
    return pairs[0] + hi[0];
}

// ---------------------------------------------------------------------------
// x86-64 AVX exact pairwise tree (f32: 256-elem chunks, f64: 64-elem chunks)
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

inline fn pairAddF32Avx(a: F32x8, b: F32x8) F32x8 {
    @setFloatMode(.strict);
    return vshufps256(a, b, "0x88") + vshufps256(a, b, "0xdd");
}

inline fn reduce4YmmF32ToQ(v0: F32x8, v1: F32x8, v2: F32x8, v3: F32x8) F32x8 {
    @setFloatMode(.strict);
    const p01 = pairAddF32Avx(v0, v1);
    const p23 = pairAddF32Avx(v2, v3);
    return pairAddF32Avx(p01, p23);
}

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
    return hsumF32x4(lo + hi);
}

inline fn hsumPairF32Avx(p01: F32x8) f32 {
    @setFloatMode(.strict);
    const q = p01 + vshufps256(p01, p01, "0xf5");
    const lo: F32x4 = @shuffle(f32, q, undefined, [4]i32{ 0, 1, 2, 3 });
    const hi: F32x4 = @shuffle(f32, q, undefined, [4]i32{ 4, 5, 6, 7 });
    const r = lo + hi;
    return r[0] + r[2];
}

inline fn reduce16F32Avx(ptr: [*]const f32) f32 {
    @setFloatMode(.strict);
    return hsumPairF32Avx(pairAddF32Avx(ptr[0..8].*, ptr[8..16].*));
}

inline fn reduce32F32Avx(ptr: [*]const f32) f32 {
    @setFloatMode(.strict);
    return reduceQToScalarF32(reduce4YmmF32ToQ(ptr[0..8].*, ptr[8..16].*, ptr[16..24].*, ptr[24..32].*));
}

inline fn reduce64F32Avx(ptr: [*]const f32) f32 {
    @setFloatMode(.strict);
    const qa = reduce4YmmF32ToQ(ptr[0..8].*, ptr[8..16].*, ptr[16..24].*, ptr[24..32].*);
    const qb = reduce4YmmF32ToQ(ptr[32..40].*, ptr[40..48].*, ptr[48..56].*, ptr[56..64].*);
    const ra: F32x4 = @as(F32x4, @shuffle(f32, qa, undefined, [4]i32{ 0, 1, 2, 3 })) +
        @as(F32x4, @shuffle(f32, qa, undefined, [4]i32{ 4, 5, 6, 7 }));
    const rb: F32x4 = @as(F32x4, @shuffle(f32, qb, undefined, [4]i32{ 0, 1, 2, 3 })) +
        @as(F32x4, @shuffle(f32, qb, undefined, [4]i32{ 4, 5, 6, 7 }));
    return hsumF32x4(pairAddF32_128(ra, rb));
}

inline fn reduce128F32Avx(ptr: [*]const f32) f32 {
    @setFloatMode(.strict);
    const r0 = reduce64F32ToYmmAvx(ptr);
    const r1 = reduce64F32ToYmmAvx(ptr + 64);
    return hsumPairF32Avx(pairAddF32Avx(r0, r1));
}

inline fn reduce256F32Avx(ptr: [*]const f32) f32 {
    @setFloatMode(.strict);
    const r0 = reduce64F32ToYmmAvx(ptr);
    const r1 = reduce64F32ToYmmAvx(ptr + 64);
    const r2 = reduce64F32ToYmmAvx(ptr + 128);
    const r3 = reduce64F32ToYmmAvx(ptr + 192);
    return reduceQToScalarF32(reduce4YmmF32ToQ(r0, r1, r2, r3));
}

inline fn pairAddF64Avx(a: F64x4, b: F64x4) F64x4 {
    @setFloatMode(.strict);
    return vshufpd256(a, b, "0x0") + vshufpd256(a, b, "0xf");
}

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

inline fn hsumPairF64Avx(p01: F64x4) f64 {
    @setFloatMode(.strict);
    const lo: F64x2 = @shuffle(f64, p01, undefined, [2]i32{ 0, 1 });
    const hi: F64x2 = @shuffle(f64, p01, undefined, [2]i32{ 2, 3 });
    const s2 = lo + hi;
    return s2[0] + s2[1];
}

inline fn hsum2PairsF64Avx(p01: F64x4, p23: F64x4) f64 {
    @setFloatMode(.strict);
    const lo01: F64x2 = @shuffle(f64, p01, undefined, [2]i32{ 0, 1 });
    const hi01: F64x2 = @shuffle(f64, p01, undefined, [2]i32{ 2, 3 });
    const q01 = lo01 + hi01;
    const lo23: F64x2 = @shuffle(f64, p23, undefined, [2]i32{ 0, 1 });
    const hi23: F64x2 = @shuffle(f64, p23, undefined, [2]i32{ 2, 3 });
    const q23 = lo23 + hi23;
    const r2 = pairAddF64_128(q01, q23);
    return r2[0] + r2[1];
}

inline fn reduce16F64Avx(ptr: [*]const f64) f64 {
    @setFloatMode(.strict);
    const p01 = pairAddF64Avx(ptr[0..4].*, ptr[4..8].*);
    const p23 = pairAddF64Avx(ptr[8..12].*, ptr[12..16].*);
    return hsum2PairsF64Avx(p01, p23);
}

inline fn reduce32F64Avx(ptr: [*]const f64) f64 {
    @setFloatMode(.strict);
    const q0 = reduce16F64ToYmmAvx(ptr);
    const q1 = reduce16F64ToYmmAvx(ptr + 16);
    return hsumPairF64Avx(pairAddF64Avx(q0, q1));
}

inline fn reduce64F64Avx(ptr: [*]const f64) f64 {
    @setFloatMode(.strict);
    const q0 = reduce16F64ToYmmAvx(ptr);
    const q1 = reduce16F64ToYmmAvx(ptr + 16);
    const q2 = reduce16F64ToYmmAvx(ptr + 32);
    const q3 = reduce16F64ToYmmAvx(ptr + 48);
    return hsum2PairsF64Avx(pairAddF64Avx(q0, q1), pairAddF64Avx(q2, q3));
}

noinline fn foldRem(
    comptime T: type,
    comptime reduce16Fn: anytype,
    comptime reduce32Fn: anytype,
    comptime reduce64Fn: anytype,
    comptime reduce128Fn: anytype,
    end_ptr: [*]const T,
    rem: usize,
) T {
    @setFloatMode(.strict);
    var end = end_ptr;
    var acc: T = -0.0;
    if (rem & 1 != 0) {
        end -= 1;
        acc = end[0];
    }
    if (rem & 2 != 0) {
        end -= 2;
        acc = addPairScalar(T, end) + acc;
    }
    if (rem & 4 != 0) {
        end -= 4;
        acc = reduce4(T, end) + acc;
    }
    if (rem & 8 != 0) {
        end -= 8;
        acc = reduce8(T, end) + acc;
    }
    if (rem & 16 != 0) {
        end -= 16;
        const b = reduce16Fn(end);
        if (rem == 16) return b;
        acc = b + acc;
    }
    if (rem & 32 != 0) {
        end -= 32;
        const b = reduce32Fn(end);
        if (rem == 32) return b;
        acc = b + acc;
    }
    if (@TypeOf(reduce64Fn) != void) {
        if (rem & 64 != 0) {
            end -= 64;
            const b = reduce64Fn(end);
            if (rem == 64) return b;
            acc = b + acc;
        }
        if (rem & 128 != 0) {
            end -= 128;
            const b = reduce128Fn(end);
            if (rem == 128) return b;
            acc = b + acc;
        }
    }
    return acc;
}

inline fn foldRem256F32Avx(end_ptr: [*]const f32, rem: usize) f32 {
    @setFloatMode(.strict);
    return foldRem(f32, reduce16F32Avx, reduce32F32Avx, reduce64F32Avx, reduce128F32Avx, end_ptr, rem);
}

inline fn foldRem64(
    comptime T: type,
    comptime reduce16Fn: anytype,
    comptime reduce32Fn: anytype,
    end_ptr: [*]const T,
    rem: usize,
) T {
    @setFloatMode(.strict);
    return foldRem(T, reduce16Fn, reduce32Fn, {}, {}, end_ptr, rem);
}

inline fn foldRem64F64Avx(end_ptr: [*]const f64, rem: usize) f64 {
    @setFloatMode(.strict);
    return foldRem64(f64, reduce16F64Avx, reduce32F64Avx, end_ptr, rem);
}

// ---------------------------------------------------------------------------
// x86-64 SSE2 exact pairwise tree (baseline and x86_64_v2; pure SSE/SSE2)
// ---------------------------------------------------------------------------

inline fn reduce16F32ToXmmSse2(ptr: [*]const f32) F32x4 {
    @setFloatMode(.strict);
    const p01 = pairAddF32_128(ptr[0..4].*, ptr[4..8].*);
    const p23 = pairAddF32_128(ptr[8..12].*, ptr[12..16].*);
    return pairAddF32_128(p01, p23);
}

inline fn reduce16F32Sse2(ptr: [*]const f32) f32 {
    @setFloatMode(.strict);
    return hsumF32x4(reduce16F32ToXmmSse2(ptr));
}

inline fn reduce32F32Sse2(ptr: [*]const f32) f32 {
    @setFloatMode(.strict);
    const q0 = reduce16F32ToXmmSse2(ptr);
    const q1 = reduce16F32ToXmmSse2(ptr + 16);
    return hsumF32x4(pairAddF32_128(q0, q1));
}

inline fn reduce64F32Sse2(ptr: [*]const f32) f32 {
    @setFloatMode(.strict);
    const q0 = reduce16F32ToXmmSse2(ptr);
    const q1 = reduce16F32ToXmmSse2(ptr + 16);
    const q2 = reduce16F32ToXmmSse2(ptr + 32);
    const q3 = reduce16F32ToXmmSse2(ptr + 48);
    return hsumF32x4(pairAddF32_128(pairAddF32_128(q0, q1), pairAddF32_128(q2, q3)));
}

inline fn foldRem64F32Sse2(end_ptr: [*]const f32, rem: usize) f32 {
    @setFloatMode(.strict);
    return foldRem64(f32, reduce16F32Sse2, reduce32F32Sse2, end_ptr, rem);
}

inline fn reduce16F64Sse2At(ptr: [*]const f64, comptime off: isize) f64 {
    @setFloatMode(.strict);
    var p: [8]f64 = undefined;
    inline for (0..8) |i| p[i] = addPairAt(f64, ptr, off + @as(isize, i * 2));
    const q0 = addScalar(f64, p[0], p[1]);
    const q1 = addScalar(f64, p[2], p[3]);
    const q2 = addScalar(f64, p[4], p[5]);
    const q3 = addScalar(f64, p[6], p[7]);
    return addScalar(f64, addScalar(f64, q0, q1), addScalar(f64, q2, q3));
}

inline fn reduce16F64Sse2(ptr: [*]const f64) f64 {
    @setFloatMode(.strict);
    return reduce16F64Sse2At(ptr, 0);
}

inline fn reduce32F64Sse2At(ptr: [*]const f64, comptime off: isize) f64 {
    @setFloatMode(.strict);
    var p: [16]f64 = undefined;
    inline for (0..16) |i| p[i] = addPairAt(f64, ptr, off + @as(isize, i * 2));
    var q: [8]f64 = undefined;
    inline for (0..8) |i| q[i] = addScalar(f64, p[2 * i], p[2 * i + 1]);
    const r0 = addScalar(f64, q[0], q[1]);
    const r1 = addScalar(f64, q[2], q[3]);
    const r2 = addScalar(f64, q[4], q[5]);
    const r3 = addScalar(f64, q[6], q[7]);
    return addScalar(f64, addScalar(f64, r0, r1), addScalar(f64, r2, r3));
}

inline fn reduce32F64Sse2(ptr: [*]const f64) f64 {
    @setFloatMode(.strict);
    return reduce32F64Sse2At(ptr, 0);
}

inline fn reduce64F64Sse2(ptr: [*]const f64) f64 {
    @setFloatMode(.strict);
    return addScalar(f64, reduce32F64Sse2At(ptr, 0), reduce32F64Sse2At(ptr, 32));
}

inline fn foldRem64F64Sse2(end_ptr: [*]const f64, rem: usize) f64 {
    @setFloatMode(.strict);
    return foldRem64(f64, reduce16F64Sse2, reduce32F64Sse2, end_ptr, rem);
}

noinline fn sumChunkedLong(
    comptime T: type,
    comptime chunk_shift: u6,
    comptime reduceChunkFn: anytype,
    comptime foldRemFn: anytype,
    src: []const T,
) T {
    @setFloatMode(.strict);
    const chunk_len: usize = @as(usize, 1) << chunk_shift;
    const chunk_mask: usize = chunk_len - 1;
    var stack: [64]T = undefined;
    var sp: usize = 0;
    var p = src.ptr;
    const total_chunks = src.len >> chunk_shift;
    var chunks: usize = 0;

    var res = while (true) {
        var cur = reduceChunkFn(p);
        p += chunk_len;
        chunks += 1;
        // Shift off trailing zeros instead of @ctz so baseline/v2 never emit BMI1 TZCNT.
        var c = chunks;
        while ((c & 1) == 0) : (c >>= 1) {
            sp -= 1;
            cur = stack[sp] + cur;
        }
        if (chunks == total_chunks) break cur;
        stack[sp] = cur;
        sp += 1;
    };

    const rem = src.len & chunk_mask;
    if (rem != 0) {
        res = res + foldRemFn(src.ptr + src.len, rem);
    }
    while (sp > 0) {
        sp -= 1;
        res = stack[sp] + res;
    }
    return res;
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
        var cur = s;
        chunks += 1;
        var c = chunks;
        while ((c & 1) == 0) : (c >>= 1) {
            sp -= 1;
            cur = stack[sp] + cur;
        }
        stack[sp] = cur;
        sp += 1;
    }

    const rem = src.len - offset;
    var end = src.ptr + src.len;
    var acc: T = undefined;
    var has_acc = false;
    if (rem & 1 != 0) {
        end -= 1;
        acc = end[0];
        has_acc = true;
    }
    if (rem & 2 != 0) {
        end -= 2;
        const b = end[0] + end[1];
        acc = if (has_acc) b + acc else b;
        has_acc = true;
    }
    if (rem & 4 != 0) {
        end -= 4;
        const b = reduce4(T, end);
        acc = if (has_acc) b + acc else b;
        has_acc = true;
    }
    if (T == f32 and (rem & 8 != 0)) {
        end -= 8;
        const b = reduce8(T, end);
        acc = if (has_acc) b + acc else b;
        has_acc = true;
    }
    if (!has_acc) {
        sp -= 1;
        acc = stack[sp];
    }
    while (sp > 0) {
        sp -= 1;
        acc = stack[sp] + acc;
    }
    return acc;
}
