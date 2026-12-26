//! Power-of-two SIMD subtree reducers, right-to-left register bit-folding, and carry-stack engine.
const F32x4 = @Vector(4, f32);
const F32x8 = @Vector(8, f32);
const F64x4 = @Vector(4, f64);

pub inline fn sumAvxGt8(comptime L: type, comptime T: type, src: []const T) T {
    @setFloatMode(.strict);
    const Avx = AvxTree(L);
    if (T == f32) {
        if (src.len >= 256) return sumChunkedLong(f32, 8, Avx.reduce256F32, Avx.foldRem256F32, src);
        return Avx.foldRem256F32(src.ptr + src.len, src.len);
    } else {
        if (src.len >= 64) return sumChunkedLong(f64, 6, Avx.reduce64F64, Avx.foldRem64F64, src);
        return Avx.foldRem64F64(src.ptr + src.len, src.len);
    }
}

pub inline fn sumSse2Gt8(comptime L: type, comptime T: type, src: []const T) T {
    @setFloatMode(.strict);
    const Sse2 = Sse2Tree(L);
    if (T == f32) {
        if (src.len >= 64) return sumChunkedLong(f32, 6, Sse2.reduce64F32, Sse2.foldRem64F32, src);
        return Sse2.foldRem64F32(src.ptr + src.len, src.len);
    } else {
        if (src.len >= 64) return sumChunkedLong(f64, 6, Sse2.reduce64F64, Sse2.foldRem64F64, src);
        return Sse2.foldRem64F64(src.ptr + src.len, src.len);
    }
}

// ---------------------------------------------------------------------------
// x86-64 AVX exact pairwise tree (f32: 256-elem chunks, f64: 64-elem chunks)
// ---------------------------------------------------------------------------

fn AvxTree(comptime L: type) type {
    return struct {
        inline fn reduce4YmmF32ToQ(v0: F32x8, v1: F32x8, v2: F32x8, v3: F32x8) F32x8 {
            @setFloatMode(.strict);
            const p01 = L.pairAddF32AvxFn(v0, v1);
            const p23 = L.pairAddF32AvxFn(v2, v3);
            return L.pairAddF32AvxFn(p01, p23);
        }

        inline fn combineQToR(qa: F32x8, qb: F32x8) F32x8 {
            @setFloatMode(.strict);
            const even = @shuffle(f32, qa, qb, [8]i32{ 0, 1, 2, 3, -1, -2, -3, -4 });
            const odd = @shuffle(f32, qa, qb, [8]i32{ 4, 5, 6, 7, -5, -6, -7, -8 });
            return even + odd;
        }

        inline fn reduce64F32ToYmm(ptr: [*]const f32) F32x8 {
            @setFloatMode(.strict);
            const qa = reduce4YmmF32ToQ(ptr[0..8].*, ptr[8..16].*, ptr[16..24].*, ptr[24..32].*);
            const qb = reduce4YmmF32ToQ(ptr[32..40].*, ptr[40..48].*, ptr[48..56].*, ptr[56..64].*);
            return combineQToR(qa, qb);
        }

        inline fn reduceQToScalarF32(q: F32x8) f32 {
            @setFloatMode(.strict);
            const lo: F32x4 = @shuffle(f32, q, undefined, [4]i32{ 0, 1, 2, 3 });
            const hi: F32x4 = @shuffle(f32, q, undefined, [4]i32{ 4, 5, 6, 7 });
            return L.hsumF32x4Fn(lo + hi);
        }

        inline fn reduce16F32(ptr: [*]const f32) f32 {
            @setFloatMode(.strict);
            return L.hsumPairF32AvxFn(L.pairAddF32AvxFn(ptr[0..8].*, ptr[8..16].*));
        }

        inline fn reduce32F32(ptr: [*]const f32) f32 {
            @setFloatMode(.strict);
            return reduceQToScalarF32(reduce4YmmF32ToQ(ptr[0..8].*, ptr[8..16].*, ptr[16..24].*, ptr[24..32].*));
        }

        inline fn reduce64F32(ptr: [*]const f32) f32 {
            @setFloatMode(.strict);
            const qa = reduce4YmmF32ToQ(ptr[0..8].*, ptr[8..16].*, ptr[16..24].*, ptr[24..32].*);
            const qb = reduce4YmmF32ToQ(ptr[32..40].*, ptr[40..48].*, ptr[48..56].*, ptr[56..64].*);
            const ra: F32x4 = @as(F32x4, @shuffle(f32, qa, undefined, [4]i32{ 0, 1, 2, 3 })) +
                @as(F32x4, @shuffle(f32, qa, undefined, [4]i32{ 4, 5, 6, 7 }));
            const rb: F32x4 = @as(F32x4, @shuffle(f32, qb, undefined, [4]i32{ 0, 1, 2, 3 })) +
                @as(F32x4, @shuffle(f32, qb, undefined, [4]i32{ 4, 5, 6, 7 }));
            return L.hsumF32x4Fn(L.pairAddF32_128Fn(ra, rb));
        }

        inline fn reduce128F32(ptr: [*]const f32) f32 {
            @setFloatMode(.strict);
            const r0 = reduce64F32ToYmm(ptr);
            const r1 = reduce64F32ToYmm(ptr + 64);
            return L.hsumPairF32AvxFn(L.pairAddF32AvxFn(r0, r1));
        }

        pub inline fn reduce256F32(ptr: [*]const f32) f32 {
            @setFloatMode(.strict);
            const r0 = reduce64F32ToYmm(ptr);
            const r1 = reduce64F32ToYmm(ptr + 64);
            const r2 = reduce64F32ToYmm(ptr + 128);
            const r3 = reduce64F32ToYmm(ptr + 192);
            return reduceQToScalarF32(reduce4YmmF32ToQ(r0, r1, r2, r3));
        }

        inline fn combineF64Q(p01: F64x4, p23: F64x4) F64x4 {
            @setFloatMode(.strict);
            const even = @shuffle(f64, p01, p23, [4]i32{ 0, 1, -1, -2 });
            const odd = @shuffle(f64, p01, p23, [4]i32{ 2, 3, -3, -4 });
            return even + odd;
        }

        inline fn reduce16F64ToYmm(ptr: [*]const f64) F64x4 {
            @setFloatMode(.strict);
            const p01 = L.pairAddF64AvxFn(ptr[0..4].*, ptr[4..8].*);
            const p23 = L.pairAddF64AvxFn(ptr[8..12].*, ptr[12..16].*);
            return combineF64Q(p01, p23);
        }

        inline fn reduce16F64(ptr: [*]const f64) f64 {
            @setFloatMode(.strict);
            const p01 = L.pairAddF64AvxFn(ptr[0..4].*, ptr[4..8].*);
            const p23 = L.pairAddF64AvxFn(ptr[8..12].*, ptr[12..16].*);
            return L.hsum2PairsF64AvxFn(p01, p23);
        }

        inline fn reduce32F64(ptr: [*]const f64) f64 {
            @setFloatMode(.strict);
            const q0 = reduce16F64ToYmm(ptr);
            const q1 = reduce16F64ToYmm(ptr + 16);
            return L.hsumPairF64AvxFn(L.pairAddF64AvxFn(q0, q1));
        }

        pub inline fn reduce64F64(ptr: [*]const f64) f64 {
            @setFloatMode(.strict);
            const q0 = reduce16F64ToYmm(ptr);
            const q1 = reduce16F64ToYmm(ptr + 16);
            const q2 = reduce16F64ToYmm(ptr + 32);
            const q3 = reduce16F64ToYmm(ptr + 48);
            return L.hsum2PairsF64AvxFn(L.pairAddF64AvxFn(q0, q1), L.pairAddF64AvxFn(q2, q3));
        }

        pub inline fn foldRem256F32(end_ptr: [*]const f32, rem: usize) f32 {
            @setFloatMode(.strict);
            return foldRem(L, f32, reduce16F32, reduce32F32, reduce64F32, reduce128F32, end_ptr, rem);
        }

        pub inline fn foldRem64F64(end_ptr: [*]const f64, rem: usize) f64 {
            @setFloatMode(.strict);
            return foldRem64(L, f64, reduce16F64, reduce32F64, end_ptr, rem);
        }
    };
}

// ---------------------------------------------------------------------------
// x86-64 SSE2 exact pairwise tree (baseline and x86_64_v2; pure SSE/SSE2)
// ---------------------------------------------------------------------------

fn Sse2Tree(comptime L: type) type {
    return struct {
        inline fn reduce16F32ToXmm(ptr: [*]const f32) F32x4 {
            @setFloatMode(.strict);
            const p01 = L.pairAddF32_128Fn(ptr[0..4].*, ptr[4..8].*);
            const p23 = L.pairAddF32_128Fn(ptr[8..12].*, ptr[12..16].*);
            return L.pairAddF32_128Fn(p01, p23);
        }

        inline fn reduce16F32(ptr: [*]const f32) f32 {
            @setFloatMode(.strict);
            return L.hsumF32x4Fn(reduce16F32ToXmm(ptr));
        }

        inline fn reduce32F32(ptr: [*]const f32) f32 {
            @setFloatMode(.strict);
            const q0 = reduce16F32ToXmm(ptr);
            const q1 = reduce16F32ToXmm(ptr + 16);
            return L.hsumF32x4Fn(L.pairAddF32_128Fn(q0, q1));
        }

        pub inline fn reduce64F32(ptr: [*]const f32) f32 {
            @setFloatMode(.strict);
            const q0 = reduce16F32ToXmm(ptr);
            const q1 = reduce16F32ToXmm(ptr + 16);
            const q2 = reduce16F32ToXmm(ptr + 32);
            const q3 = reduce16F32ToXmm(ptr + 48);
            return L.hsumF32x4Fn(L.pairAddF32_128Fn(L.pairAddF32_128Fn(q0, q1), L.pairAddF32_128Fn(q2, q3)));
        }

        pub inline fn foldRem64F32(end_ptr: [*]const f32, rem: usize) f32 {
            @setFloatMode(.strict);
            return foldRem64(L, f32, reduce16F32, reduce32F32, end_ptr, rem);
        }

        inline fn reduce16F64At(ptr: [*]const f64, comptime off: isize) f64 {
            @setFloatMode(.strict);
            var p: [8]f64 = undefined;
            inline for (0..8) |i| p[i] = L.addPairAtFn(f64, ptr, off + @as(isize, i * 2));
            const q0 = L.addScalarFn(f64, p[0], p[1]);
            const q1 = L.addScalarFn(f64, p[2], p[3]);
            const q2 = L.addScalarFn(f64, p[4], p[5]);
            const q3 = L.addScalarFn(f64, p[6], p[7]);
            return L.addScalarFn(f64, L.addScalarFn(f64, q0, q1), L.addScalarFn(f64, q2, q3));
        }

        inline fn reduce16F64(ptr: [*]const f64) f64 {
            @setFloatMode(.strict);
            return reduce16F64At(ptr, 0);
        }

        inline fn reduce32F64At(ptr: [*]const f64, comptime off: isize) f64 {
            @setFloatMode(.strict);
            var p: [16]f64 = undefined;
            inline for (0..16) |i| p[i] = L.addPairAtFn(f64, ptr, off + @as(isize, i * 2));
            var q: [8]f64 = undefined;
            inline for (0..8) |i| q[i] = L.addScalarFn(f64, p[2 * i], p[2 * i + 1]);
            const r0 = L.addScalarFn(f64, q[0], q[1]);
            const r1 = L.addScalarFn(f64, q[2], q[3]);
            const r2 = L.addScalarFn(f64, q[4], q[5]);
            const r3 = L.addScalarFn(f64, q[6], q[7]);
            return L.addScalarFn(f64, L.addScalarFn(f64, r0, r1), L.addScalarFn(f64, r2, r3));
        }

        inline fn reduce32F64(ptr: [*]const f64) f64 {
            @setFloatMode(.strict);
            return reduce32F64At(ptr, 0);
        }

        pub inline fn reduce64F64(ptr: [*]const f64) f64 {
            @setFloatMode(.strict);
            return L.addScalarFn(f64, reduce32F64At(ptr, 0), reduce32F64At(ptr, 32));
        }

        pub inline fn foldRem64F64(end_ptr: [*]const f64, rem: usize) f64 {
            @setFloatMode(.strict);
            return foldRem64(L, f64, reduce16F64, reduce32F64, end_ptr, rem);
        }
    };
}

// ---------------------------------------------------------------------------
// Zero-stack right-to-left bit-folding & binary-counter carry-stack engine
// ---------------------------------------------------------------------------

noinline fn foldRem(
    comptime L: type,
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
        acc = L.addPairScalarFn(T, end) + acc;
    }
    if (rem & 4 != 0) {
        end -= 4;
        acc = L.reduce4Fn(T, end) + acc;
    }
    if (rem & 8 != 0) {
        end -= 8;
        acc = L.reduce8Fn(T, end) + acc;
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

inline fn foldRem64(
    comptime L: type,
    comptime T: type,
    comptime reduce16Fn: anytype,
    comptime reduce32Fn: anytype,
    end_ptr: [*]const T,
    rem: usize,
) T {
    @setFloatMode(.strict);
    return foldRem(L, T, reduce16Fn, reduce32Fn, {}, {}, end_ptr, rem);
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
