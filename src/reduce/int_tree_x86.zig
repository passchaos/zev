const std = @import("std");
const builtin = @import("builtin");
const wide = @import("saturating_x86_wide.zig");
const u16_x86 = @import("saturating_x86_u16.zig");
const wrapping_widen = @import("wrapping_widen.zig");

const llvm_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
pub const has_sse2 = llvm_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
pub const has_ssse3 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3);
pub const has_sse41 = has_ssse3 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_1);
pub const has_sse42 = has_sse41 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2);
pub const has_avx2 = has_sse42 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

pub const U8x16 = @Vector(16, u8);
pub const I8x16 = @Vector(16, i8);
pub const U16x8 = @Vector(8, u16);
pub const I16x8 = @Vector(8, i16);
pub const U32x4 = @Vector(4, u32);
pub const I32x4 = @Vector(4, i32);
pub const U64x2 = @Vector(2, u64);
pub const I64x2 = @Vector(2, i64);

pub const U8x32 = @Vector(32, u8);
pub const I8x32 = @Vector(32, i8);
pub const U16x16 = @Vector(16, u16);
pub const I16x16 = @Vector(16, i16);
pub const U32x8 = @Vector(8, u32);
pub const I32x8 = @Vector(8, i32);
pub const U64x4 = @Vector(4, u64);
pub const I64x4 = @Vector(4, i64);

const loadV = wide.loadV;
const pmaddWd128 = u16_x86.pmaddWd128;
const pmaddWd256 = u16_x86.pmaddWd256;

fn Vec128(comptime T: type) type {
    return @Vector(16 / @sizeOf(T), T);
}

fn Vec256(comptime T: type) type {
    return @Vector(32 / @sizeOf(T), T);
}

pub fn supported(comptime T: type, comptime Acc: type) bool {
    if (!has_sse2) return false;
    const ti = @typeInfo(T);
    const ai = @typeInfo(Acc);
    if (ti != .int or ai != .int or ai.int.signedness != .signed) return false;
    const tb = ti.int.bits;
    const ab = ai.int.bits;
    if (tb != 8 and tb != 16 and tb != 32 and tb != 64) return false;
    if (ab != 8 and ab != 16 and ab != 32 and ab != 64) return false;
    return if (ti.int.signedness == .signed) ab >= tb else ab > tb;
}

pub inline fn sum(comptime T: type, comptime Acc: type, src: []const T) Acc {
    comptime std.debug.assert(supported(T, Acc));
    if (comptime @typeInfo(T).int.signedness == .unsigned) {
        const sat_x86 = @import("saturating_x86.zig");
        const UAcc = @Int(.unsigned, @bitSizeOf(Acc));
        return @intCast(@min(sat_x86.sum(T, UAcc, src), @as(UAcc, std.math.maxInt(Acc))));
    }
    if (comptime T != Acc) {
        const safe_len = comptime @import("../reduce.zig").maxSafeWideningLen(T, Acc);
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
// Low-level SIMD Primitives (SSE2 / AVX2)
// ============================================================================

pub inline fn readU32(ptr: [*]const u8) u32 {
    return @as(*align(1) const u32, @ptrCast(ptr)).*;
}

pub inline fn readU64(ptr: [*]const u8) u64 {
    return @as(*align(1) const u64, @ptrCast(ptr)).*;
}

pub inline fn packuswb128(a: I16x8, b: I16x8) U8x16 {
    return @extern(*const fn (I16x8, I16x8) callconv(.c) U8x16, .{ .name = "llvm.x86.sse2.packuswb.128" })(a, b);
}

pub inline fn packuswb256(a: I16x16, b: I16x16) U8x32 {
    return @extern(*const fn (I16x16, I16x16) callconv(.c) U8x32, .{ .name = "llvm.x86.avx2.packuswb" })(a, b);
}

pub inline fn packssdw128(a: I32x4, b: I32x4) I16x8 {
    return @extern(*const fn (I32x4, I32x4) callconv(.c) I16x8, .{ .name = "llvm.x86.sse2.packssdw.128" })(a, b);
}

pub inline fn packssdw256(a: I32x8, b: I32x8) I16x16 {
    return @extern(*const fn (I32x8, I32x8) callconv(.c) I16x16, .{ .name = "llvm.x86.avx2.packssdw" })(a, b);
}

pub inline fn psadBw128(a: U8x16, b: U8x16) U64x2 {
    return @extern(*const fn (U8x16, U8x16) callconv(.c) U64x2, .{ .name = "llvm.x86.sse2.psad.bw" })(a, b);
}

pub inline fn psadBw256(a: U8x32, b: U8x32) U64x4 {
    return @extern(*const fn (U8x32, U8x32) callconv(.c) U64x4, .{ .name = "llvm.x86.avx2.psad.bw" })(a, b);
}

pub inline fn shiftRightBytes128(comptime V: type, v: V, comptime byte_shift: usize) V {
    const b: U8x16 = @bitCast(v);
    const zero: U8x16 = @splat(0);
    const mask = comptime blk: {
        @setEvalBranchQuota(10000);
        var m: [16]i32 = undefined;
        for (0..16) |i| m[i] = if (i + byte_shift < 16) @intCast(i + byte_shift) else -1;
        break :blk m;
    };
    return @bitCast(@shuffle(u8, b, zero, mask));
}

pub inline fn shiftRightBytes256(comptime V: type, v: V, comptime byte_shift: usize) V {
    const b: U8x32 = @bitCast(v);
    const zero: U8x32 = @splat(0);
    const mask = comptime blk: {
        @setEvalBranchQuota(10000);
        var m: [32]i32 = undefined;
        for (0..16) |i| {
            m[i] = if (i + byte_shift < 16) @intCast(i + byte_shift) else -1;
            m[16 + i] = if (i + byte_shift < 16) @intCast(16 + i + byte_shift) else -1;
        }
        break :blk m;
    };
    return @bitCast(@shuffle(u8, b, zero, mask));
}

inline fn lo128(comptime T: type, v: Vec256(T)) Vec128(T) {
    const N = 16 / @sizeOf(T);
    const mask = comptime blk: {
        var m: [N]i32 = undefined;
        for (0..N) |i| m[i] = @intCast(i);
        break :blk m;
    };
    return @shuffle(T, v, undefined, mask);
}

inline fn hi128(comptime T: type, v: Vec256(T)) Vec128(T) {
    const N = 16 / @sizeOf(T);
    const mask = comptime blk: {
        var m: [N]i32 = undefined;
        for (0..N) |i| m[i] = @intCast(N + i);
        break :blk m;
    };
    return @shuffle(T, v, undefined, mask);
}

// Fast 2-cycle latency GPR i64 saturating add: rail depends only on rhs sign.
pub inline fn addSatI64(acc: i64, x: i64) i64 {
    const max_i64: u64 = 0x7fff_ffff_ffff_ffff;
    const sign_bit: u64 = @as(u64, @bitCast(x)) >> 63;
    const rail: i64 = @bitCast(max_i64 +% sign_bit);
    const ov = @addWithOverflow(acc, x);
    return if (ov[1] != 0) rail else ov[0];
}

inline fn addPair(comptime T: type, ptr: [*]const T) T {
    if (comptime T == i64) return addSatI64(ptr[0], ptr[1]);
    return ptr[0] +| ptr[1];
}

// ============================================================================
// Generic Pairwise Saturating SIMD Reduction Primitives (i8 / i16 / i32 / i64)
// ============================================================================

inline fn pairAdd128(comptime T: type, a: Vec128(T), b: Vec128(T)) Vec128(T) {
    if (comptime T == i8) {
        const mask: U16x8 = @splat(0x00FF);
        const ua: U16x8 = @bitCast(a);
        const ub: U16x8 = @bitCast(b);
        const even: I8x16 = @bitCast(packuswb128(@bitCast(ua & mask), @bitCast(ub & mask)));
        const odd: I8x16 = @bitCast(packuswb128(@bitCast(ua >> @splat(8)), @bitCast(ub >> @splat(8))));
        return even +| odd;
    }
    if (comptime T == i16) {
        const ones: I16x8 = @splat(1);
        return packssdw128(pmaddWd128(a, ones), pmaddWd128(b, ones));
    }
    if (comptime T == i32) {
        return @shuffle(i32, a, b, [4]i32{ 0, 2, -1, -3 }) +| @shuffle(i32, a, b, [4]i32{ 1, 3, -2, -4 });
    }
    if (comptime T == i64) {
        return @shuffle(i64, a, b, [2]i32{ 0, -1 }) +| @shuffle(i64, a, b, [2]i32{ 1, -2 });
    }
    unreachable;
}

inline fn inLanePairAdd256(comptime T: type, a: Vec256(T), b: Vec256(T)) Vec256(T) {
    if (comptime T == i8) {
        const mask: U16x16 = @splat(0x00FF);
        const ua: U16x16 = @bitCast(a);
        const ub: U16x16 = @bitCast(b);
        const even: I8x32 = @bitCast(packuswb256(@bitCast(ua & mask), @bitCast(ub & mask)));
        const odd: I8x32 = @bitCast(packuswb256(@bitCast(ua >> @splat(8)), @bitCast(ub >> @splat(8))));
        return even +| odd;
    }
    if (comptime T == i16) {
        const ones: I16x16 = @splat(1);
        return packssdw256(pmaddWd256(a, ones), pmaddWd256(b, ones));
    }
    if (comptime T == i32) {
        return @shuffle(i32, a, b, [8]i32{ 0, 2, -1, -3, 4, 6, -5, -7 }) +|
            @shuffle(i32, a, b, [8]i32{ 1, 3, -2, -4, 5, 7, -6, -8 });
    }
    if (comptime T == i64) {
        return @shuffle(i64, a, b, [4]i32{ 0, -1, 2, -3 }) +| @shuffle(i64, a, b, [4]i32{ 1, -2, 3, -4 });
    }
    unreachable;
}

inline fn hsum128(comptime T: type, v: Vec128(T)) T {
    const V = Vec128(T);
    var s = v;
    comptime var shift: usize = @sizeOf(T);
    inline while (shift <= 8) : (shift *= 2) s = s +| shiftRightBytes128(V, s, shift);
    return s[0];
}

inline fn hsum256(comptime T: type, v: Vec256(T)) T {
    const V = Vec256(T);
    var s = v;
    comptime var shift: usize = @sizeOf(T);
    inline while (shift <= 8) : (shift *= 2) s = s +| shiftRightBytes256(V, s, shift);
    const r = lo128(T, s) +| hi128(T, s);
    return r[0];
}

inline fn reduce2Vecs256(comptime T: type, ptr: [*]const T) T {
    const V256 = Vec256(T);
    const V128 = Vec128(T);
    const N = 32 / @sizeOf(T);
    var p = inLanePairAdd256(T, loadV(V256, ptr), loadV(V256, ptr + N));
    comptime var shift: usize = @sizeOf(T);
    inline while (shift <= 4) : (shift *= 2) p = p +| shiftRightBytes256(V256, p, shift);
    var r = lo128(T, p) +| hi128(T, p);
    r = r +| shiftRightBytes128(V128, r, 8);
    return r[0];
}

inline fn reduce4Vecs256(comptime T: type, ptr: [*]const T) T {
    const V256 = Vec256(T);
    const V128 = Vec128(T);
    const N = 32 / @sizeOf(T);
    const p01 = inLanePairAdd256(T, loadV(V256, ptr), loadV(V256, ptr + N));
    const p23 = inLanePairAdd256(T, loadV(V256, ptr + 2 * N), loadV(V256, ptr + 3 * N));
    if (comptime T == i64) {
        const q01 = lo128(i64, p01) +| hi128(i64, p01);
        const q23 = lo128(i64, p23) +| hi128(i64, p23);
        return hsum128(i64, pairAdd128(i64, q01, q23));
    }
    var q = inLanePairAdd256(T, p01, p23);
    comptime var shift: usize = @sizeOf(T);
    inline while (shift < 4) : (shift *= 2) q = q +| shiftRightBytes256(V256, q, shift);
    var r = lo128(T, q) +| hi128(T, q);
    r = r +| shiftRightBytes128(V128, r, 4);
    r = r +| shiftRightBytes128(V128, r, 8);
    return r[0];
}

inline fn reduce2Vecs128(comptime T: type, ptr: [*]const T) T {
    const V128 = Vec128(T);
    const N = 16 / @sizeOf(T);
    return hsum128(T, pairAdd128(T, loadV(V128, ptr), loadV(V128, ptr + N)));
}

inline fn reduce4Vecs128(comptime T: type, ptr: [*]const T) T {
    const V128 = Vec128(T);
    const N = 16 / @sizeOf(T);
    const p01 = pairAdd128(T, loadV(V128, ptr), loadV(V128, ptr + N));
    const p23 = pairAdd128(T, loadV(V128, ptr + 2 * N), loadV(V128, ptr + 3 * N));
    return hsum128(T, pairAdd128(T, p01, p23));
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

pub inline fn reduce4(comptime T: type, ptr: [*]const T) T {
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

pub inline fn reduce8(comptime T: type, ptr: [*]const T) T {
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

pub inline fn reduce128I8ToI16(ptr: [*]const i8) i16 {
    if (comptime has_avx2) {
        const zero: U8x32 = @splat(0);
        const bias: U8x32 = @splat(0x80);
        const s0 = psadBw256(zero, loadV(U8x32, @ptrCast(ptr)) ^ bias);
        const s1 = psadBw256(zero, loadV(U8x32, @ptrCast(ptr + 32)) ^ bias);
        const s2 = psadBw256(zero, loadV(U8x32, @ptrCast(ptr + 64)) ^ bias);
        const s3 = psadBw256(zero, loadV(U8x32, @ptrCast(ptr + 96)) ^ bias);
        const total_u16: u16 = @truncate(@reduce(.Add, (s0 +% s1) +% (s2 +% s3)));
        return @bitCast(total_u16 -% (128 * 128));
    } else {
        const zero: U8x16 = @splat(0);
        const bias: U8x16 = @splat(0x80);
        var s0 = psadBw128(zero, loadV(U8x16, @ptrCast(ptr)) ^ bias) +%
            psadBw128(zero, loadV(U8x16, @ptrCast(ptr + 16)) ^ bias);
        var s1 = psadBw128(zero, loadV(U8x16, @ptrCast(ptr + 32)) ^ bias) +%
            psadBw128(zero, loadV(U8x16, @ptrCast(ptr + 48)) ^ bias);
        s0 +%= psadBw128(zero, loadV(U8x16, @ptrCast(ptr + 64)) ^ bias) +%
            psadBw128(zero, loadV(U8x16, @ptrCast(ptr + 80)) ^ bias);
        s1 +%= psadBw128(zero, loadV(U8x16, @ptrCast(ptr + 96)) ^ bias) +%
            psadBw128(zero, loadV(U8x16, @ptrCast(ptr + 112)) ^ bias);
        const sum2 = s0 +% s1;
        const total_u16: u16 = @truncate(sum2[0] +% sum2[1]);
        return @bitCast(total_u16 -% (128 * 128));
    }
}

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
            reduce128I8ToI16(p)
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
