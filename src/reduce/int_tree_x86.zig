//! Zero-stack pairwise saturating integer tree reduction (`sumTreeAs`):
//! `0..8` register leaves, `4..256` power-of-two subtree reducers, right-to-left
//! remainder bit-folding, iterative carry-stack engine, and widening signed trees.
const std = @import("std");
const wrapping_widen = @import("wrapping_widen.zig");
const prim = @import("int_tree_prim_x86.zig");

const has_sse42 = prim.has_sse42;
const has_avx2 = prim.has_avx2;

const I8x16 = prim.I8x16;
const I16x8 = prim.I16x8;
const I32x4 = prim.I32x4;
const U64x2 = prim.U64x2;

const I8x32 = prim.I8x32;
const I16x16 = prim.I16x16;
const I32x8 = prim.I32x8;
const I64x4 = prim.I64x4;

const loadV = prim.loadV;
const readU32 = prim.readU32;
const readU64 = prim.readU64;
const shiftRightBytes128 = prim.shiftRightBytes128;
const addSatI64 = prim.addSatI64;
const addPair = prim.addPair;
const hsum128 = prim.hsum128;
const hsum256 = prim.hsum256;
const reduce2Vecs256 = prim.reduce2Vecs256;
const reduce4Vecs256 = prim.reduce4Vecs256;
const reduce2Vecs128 = prim.reduce2Vecs128;
const reduce4Vecs128 = prim.reduce4Vecs128;

pub const supported = prim.supported;

pub inline fn sum(comptime T: type, comptime Acc: type, src: []const T) Acc {
    comptime std.debug.assert(supported(T, Acc));
    if (comptime @typeInfo(T).int.signedness == .unsigned) {
        const sat_x86 = @import("saturating_x86.zig");
        const UAcc = @Int(.unsigned, @bitSizeOf(Acc));
        return @intCast(@min(sat_x86.sum(T, UAcc, src), @as(UAcc, std.math.maxInt(Acc))));
    }
    if (comptime T != Acc) {
        const safe_len = comptime prim.maxSafeWideningLen(T, Acc);
        if (src.len <= safe_len) return wrapping_widen.sum(T, Acc, src);
        return sumWideningTree(T, Acc, src);
    }
    if (src.len <= 8) return sumShort0To8(T, src.ptr, src.len);
    if (comptime has_avx2 and T != i64) {
        if (src.len >= 256) return sumChunkedLong(T, 8, src);
        return foldRem(T, 256, src.ptr + src.len, src.len);
    }
    if (src.len >= 64) return sumChunkedLong(T, 6, src);
    return foldRem(T, 64, src.ptr + src.len, src.len);
}

// ============================================================================
// Power-of-Two Subtree Reducers (4, 8, 16, 32, 64, 128, 256 elements)
// ============================================================================

inline fn sumShort0To8(comptime T: type, ptr: [*]const T, len: usize) T {
    if (len == 0) return 0;
    if (len == 1) return ptr[0];
    if (len == 8) return reduce8(T, ptr);
    if (len < 4) {
        const s01 = addPair(T, ptr);
        return if (len == 3) s01 +| ptr[2] else s01;
    }
    const b4 = reduce4(T, ptr);
    if (len == 4) return b4;
    if (len == 5) return b4 +| ptr[4];
    const b2 = addPair(T, ptr + 4);
    return b4 +| (if (len == 7) b2 +| ptr[6] else b2);
}

inline fn reduce4(comptime T: type, ptr: [*]const T) T {
    if (comptime T == i8) {
        var v: I8x16 = @bitCast(@Vector(4, u32){ readU32(@ptrCast(ptr)), 0, 0, 0 });
        v = v +| shiftRightBytes128(I8x16, v, 1);
        v = v +| shiftRightBytes128(I8x16, v, 2);
        return v[0];
    }
    if (comptime T == i16) {
        var v: I16x8 = @bitCast(U64x2{ readU64(@ptrCast(ptr)), 0 });
        v = v +| shiftRightBytes128(I16x8, v, 2);
        v = v +| shiftRightBytes128(I16x8, v, 4);
        return v[0];
    }
    if (comptime T == i32) return hsum128(i32, loadV(I32x4, ptr));
    if (comptime T == i64) {
        if (comptime has_avx2) return hsum256(i64, loadV(I64x4, ptr));
        if (comptime has_sse42) return reduce2Vecs128(i64, ptr);
        return addSatI64(addSatI64(ptr[0], ptr[1]), addSatI64(ptr[2], ptr[3]));
    }
    unreachable;
}

inline fn reduce8(comptime T: type, ptr: [*]const T) T {
    if (comptime T == i8) {
        var v: I8x16 = @bitCast(U64x2{ readU64(@ptrCast(ptr)), 0 });
        v = v +| shiftRightBytes128(I8x16, v, 1);
        v = v +| shiftRightBytes128(I8x16, v, 2);
        v = v +| shiftRightBytes128(I8x16, v, 4);
        return v[0];
    }
    if (comptime T == i16) return hsum128(i16, loadV(I16x8, ptr));
    if (comptime T == i32) {
        if (comptime has_avx2) return hsum256(i32, loadV(I32x8, ptr));
        return reduce2Vecs128(i32, ptr);
    }
    if (comptime T == i64) {
        if (comptime has_avx2) return reduce2Vecs256(i64, ptr);
        if (comptime has_sse42) return reduce4Vecs128(i64, ptr);
        return addSatI64(reduce4(i64, ptr), reduce4(i64, ptr + 4));
    }
    unreachable;
}

inline fn reduce16(comptime T: type, ptr: [*]const T) T {
    if (comptime T == i8) return hsum128(i8, loadV(I8x16, ptr));
    if (comptime T == i16) return if (has_avx2) hsum256(i16, loadV(I16x16, ptr)) else reduce2Vecs128(i16, ptr);
    if (comptime T == i32) return if (has_avx2) reduce2Vecs256(i32, ptr) else reduce4Vecs128(i32, ptr);
    if (comptime T == i64) {
        if (comptime has_avx2) return reduce4Vecs256(i64, ptr);
        if (comptime has_sse42) return reduce8(i64, ptr) +| reduce8(i64, ptr + 8);
        return addSatI64(reduce8(i64, ptr), reduce8(i64, ptr + 8));
    }
    unreachable;
}

inline fn reduce32(comptime T: type, ptr: [*]const T) T {
    if (comptime T == i8) return if (has_avx2) hsum256(i8, loadV(I8x32, ptr)) else reduce2Vecs128(i8, ptr);
    if (comptime T == i16) return if (has_avx2) reduce2Vecs256(i16, ptr) else reduce4Vecs128(i16, ptr);
    if (comptime T == i32) return if (has_avx2) reduce4Vecs256(i32, ptr) else reduce16(i32, ptr) +| reduce16(i32, ptr + 16);
    if (comptime T == i64) {
        if (comptime !has_sse42) return addSatI64(reduce16(i64, ptr), reduce16(i64, ptr + 16));
        return reduce16(i64, ptr) +| reduce16(i64, ptr + 16);
    }
    unreachable;
}

inline fn reduce64(comptime T: type, ptr: [*]const T) T {
    if (comptime has_avx2) {
        if (comptime T == i8) return reduce2Vecs256(i8, ptr);
        if (comptime T == i16) return reduce4Vecs256(i16, ptr);
    } else if (comptime T == i8) {
        return reduce4Vecs128(i8, ptr);
    }
    if (comptime T == i64 and !has_sse42) return addSatI64(reduce32(i64, ptr), reduce32(i64, ptr + 32));
    return reduce32(T, ptr) +| reduce32(T, ptr + 32);
}

inline fn reduce128(comptime T: type, ptr: [*]const T) T {
    if (comptime has_avx2 and T == i8) return reduce4Vecs256(i8, ptr);
    return reduce64(T, ptr) +| reduce64(T, ptr + 64);
}

inline fn reduce256(comptime T: type, ptr: [*]const T) T {
    return reduce128(T, ptr) +| reduce128(T, ptr + 128);
}

// ============================================================================
// Remainder Folding & Iterative Carry-Stack Long Reduction
// ============================================================================

noinline fn foldRem(comptime T: type, comptime max_chunk: usize, end_ptr: [*]const T, rem: usize) T {
    var end = end_ptr;
    var acc: T = 0;
    if (rem & 1 != 0) {
        end -= 1;
        acc = end[0];
    }
    if (rem & 2 != 0) {
        end -= 2;
        acc = addPair(T, end) +| acc;
    }
    if (rem & 4 != 0) {
        end -= 4;
        acc = reduce4(T, end) +| acc;
    }
    if (rem & 8 != 0) {
        end -= 8;
        acc = reduce8(T, end) +| acc;
    }
    if (rem & 16 != 0) {
        end -= 16;
        const b = reduce16(T, end);
        acc = if (rem == 16) return b else b +| acc;
    }
    if (rem & 32 != 0) {
        end -= 32;
        const b = reduce32(T, end);
        acc = if (rem == 32) return b else b +| acc;
    }
    if (comptime max_chunk >= 256) {
        if (rem & 64 != 0) {
            end -= 64;
            const b = reduce64(T, end);
            acc = if (rem == 64) return b else b +| acc;
        }
        if (rem & 128 != 0) {
            end -= 128;
            const b = reduce128(T, end);
            acc = if (rem == 128) return b else b +| acc;
        }
    }
    return acc;
}

noinline fn sumChunkedLong(comptime T: type, comptime chunk_shift: u6, src: []const T) T {
    const chunk_len: usize = @as(usize, 1) << chunk_shift;
    const chunk_mask: usize = chunk_len - 1;
    var stack: [64]T = undefined;
    var sp: usize = 0;
    var p = src.ptr;
    const total_chunks = src.len >> chunk_shift;
    var chunks: usize = 0;

    var res = while (true) {
        var cur = if (comptime chunk_shift == 8) reduce256(T, p) else reduce64(T, p);
        p += chunk_len;
        chunks += 1;
        // Shift off trailing zeros instead of @ctz so baseline/v2 never emit BMI1 TZCNT.
        var c = chunks;
        while ((c & 1) == 0) : (c >>= 1) {
            sp -= 1;
            cur = stack[sp] +| cur;
        }
        if (chunks == total_chunks) break cur;
        stack[sp] = cur;
        sp += 1;
    };

    const rem = src.len & chunk_mask;
    if (rem != 0) {
        res = res +| foldRem(T, chunk_len, src.ptr + src.len, rem);
    }
    while (sp > 0) {
        sp -= 1;
        res = stack[sp] +| res;
    }
    return res;
}

// ============================================================================
// Widening Signed Pairwise Tree (for src.len > maxSafeWideningLen(T, Acc))
// ============================================================================

noinline fn sumWideningTree(comptime T: type, comptime Acc: type, src: []const T) Acc {
    const chunk_shift: u6 = comptime switch (T) {
        i8 => if (Acc == i16) 7 else if (Acc == i32) 23 else 47,
        i16 => if (Acc == i32) 15 else 47,
        i32 => 31,
        else => unreachable,
    };
    const chunk_len: usize = @as(usize, 1) << chunk_shift;
    const chunk_mask: usize = chunk_len - 1;
    if (src.len <= chunk_len) return wrapping_widen.sum(T, Acc, src);

    var stack: [64]Acc = undefined;
    var sp: usize = 0;
    var p = src.ptr;
    const total_chunks = src.len >> chunk_shift;
    var chunks: usize = 0;

    var res = while (true) {
        var cur: Acc = if (comptime T == i8 and Acc == i16)
            prim.reduce128I8ToI16(p)
        else
            wrapping_widen.sum(T, Acc, p[0..chunk_len]);
        p += chunk_len;
        chunks += 1;
        var c = chunks;
        while ((c & 1) == 0) : (c >>= 1) {
            sp -= 1;
            cur = stack[sp] +| cur;
        }
        if (chunks == total_chunks) break cur;
        stack[sp] = cur;
        sp += 1;
    };

    const rem = src.len & chunk_mask;
    if (rem != 0) {
        res = res +| wrapping_widen.sum(T, Acc, src[src.len - rem ..]);
    }
    while (sp > 0) {
        sp -= 1;
        res = stack[sp] +| res;
    }
    return res;
}
