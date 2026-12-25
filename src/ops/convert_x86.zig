const std = @import("std");
const nx = @import("numeric_x86.zig");

const has_sse2 = nx.has_sse2;
const has_sse41 = nx.has_sse41;
const has_avx = nx.has_avx;
const has_avx2 = nx.has_avx2;

const F32x4 = nx.F32x4;
const F32x8 = nx.F32x8;
const F64x2 = nx.F64x2;
const F64x4 = nx.F64x4;
const I8x16 = @Vector(16, i8);
const I8x32 = @Vector(32, i8);
const U8x16 = @Vector(16, u8);
const U8x32 = @Vector(32, u8);
const I16x8 = @Vector(8, i16);
const I16x16 = @Vector(16, i16);
const U16x8 = @Vector(8, u16);
const U16x16 = @Vector(16, u16);
const I32x4 = @Vector(4, i32);
const I32x8 = @Vector(8, i32);
const U32x4 = @Vector(4, u32);
const U32x8 = @Vector(8, u32);
const I64x2 = @Vector(2, i64);
const I64x4 = @Vector(4, i64);
const U64x2 = @Vector(2, u64);
const U64x4 = @Vector(4, u64);

// Direct @extern calls avoid taking an intrinsic address in Debug locals.
inline fn cvttPs2Dq128(v: F32x4) I32x4 {
    return @extern(*const fn (F32x4) callconv(.c) I32x4, .{ .name = "llvm.x86.sse2.cvttps2dq" })(v);
}
inline fn cvttPs2Dq256(v: F32x8) I32x8 {
    return @extern(*const fn (F32x8) callconv(.c) I32x8, .{ .name = "llvm.x86.avx.cvtt.ps2dq.256" })(v);
}
inline fn cvttPd2Dq128(v: F64x2) I32x4 {
    return @extern(*const fn (F64x2) callconv(.c) I32x4, .{ .name = "llvm.x86.sse2.cvttpd2dq" })(v);
}
inline fn cvttPd2Dq256(v: F64x4) I32x4 {
    return @extern(*const fn (F64x4) callconv(.c) I32x4, .{ .name = "llvm.x86.avx.cvtt.pd2dq.256" })(v);
}
inline fn cvttSd2Si64(v: F64x2) i64 {
    return @extern(*const fn (F64x2) callconv(.c) i64, .{ .name = "llvm.x86.sse2.cvttsd2si64" })(v);
}
inline fn psrlvQ128(a: U64x2, b: U64x2) U64x2 {
    return @extern(*const fn (U64x2, U64x2) callconv(.c) U64x2, .{ .name = "llvm.x86.avx2.psrlv.q" })(a, b);
}
inline fn psrlvQ256(a: U64x4, b: U64x4) U64x4 {
    return @extern(*const fn (U64x4, U64x4) callconv(.c) U64x4, .{ .name = "llvm.x86.avx2.psrlv.q.256" })(a, b);
}
inline fn packssdw128(a: I32x4, b: I32x4) I16x8 {
    return @extern(*const fn (I32x4, I32x4) callconv(.c) I16x8, .{ .name = "llvm.x86.sse2.packssdw.128" })(a, b);
}
inline fn packssdw256(a: I32x8, b: I32x8) I16x16 {
    return @extern(*const fn (I32x8, I32x8) callconv(.c) I16x16, .{ .name = "llvm.x86.avx2.packssdw" })(a, b);
}
inline fn packusdw128(a: I32x4, b: I32x4) U16x8 {
    return @extern(*const fn (I32x4, I32x4) callconv(.c) U16x8, .{ .name = "llvm.x86.sse41.packusdw" })(a, b);
}
inline fn packusdw256(a: I32x8, b: I32x8) U16x16 {
    return @extern(*const fn (I32x8, I32x8) callconv(.c) U16x16, .{ .name = "llvm.x86.avx2.packusdw" })(a, b);
}
inline fn packsswb128(a: I16x8, b: I16x8) I8x16 {
    return @extern(*const fn (I16x8, I16x8) callconv(.c) I8x16, .{ .name = "llvm.x86.sse2.packsswb.128" })(a, b);
}
inline fn packsswb256(a: I16x16, b: I16x16) I8x32 {
    return @extern(*const fn (I16x16, I16x16) callconv(.c) I8x32, .{ .name = "llvm.x86.avx2.packsswb" })(a, b);
}
inline fn packuswb128(a: I16x8, b: I16x8) U8x16 {
    return @extern(*const fn (I16x8, I16x8) callconv(.c) U8x16, .{ .name = "llvm.x86.sse2.packuswb.128" })(a, b);
}
inline fn packuswb256(a: I16x16, b: I16x16) U8x32 {
    return @extern(*const fn (I16x16, I16x16) callconv(.c) U8x32, .{ .name = "llvm.x86.avx2.packuswb" })(a, b);
}

inline fn mask64(comptime W: usize, cond: @Vector(W, bool)) @Vector(W, u64) {
    return @select(u64, cond, @as(@Vector(W, u64), @splat(std.math.maxInt(u64))), @as(@Vector(W, u64), @splat(0)));
}

inline fn iotaMask(comptime W: usize) [W]i32 {
    var m: [W]i32 = undefined;
    for (&m, 0..) |*slot, i| slot.* = @intCast(i);
    return m;
}

inline fn cvttSd2Si64Chunk(comptime W: usize, v: @Vector(W, f64)) @Vector(W, i64) {
    if (W == 4) {
        const lo: F64x2 = @shuffle(f64, v, undefined, [2]i32{ 0, 1 });
        const hi: F64x2 = @shuffle(f64, v, undefined, [2]i32{ 2, 3 });
        const lo1: F64x2 = @shuffle(f64, lo, undefined, [2]i32{ 1, 0 });
        const hi1: F64x2 = @shuffle(f64, hi, undefined, [2]i32{ 1, 0 });
        return .{ cvttSd2Si64(lo), cvttSd2Si64(lo1), cvttSd2Si64(hi), cvttSd2Si64(hi1) };
    }
    const v1: F64x2 = @shuffle(f64, v, undefined, [2]i32{ 1, 0 });
    return .{ cvttSd2Si64(v), cvttSd2Si64(v1) };
}

// ---------------------------------------------------------------------------
// floatToIntSat (SSE2 / SSE4.1 / AVX / AVX2)
// Exact Zev contract: truncate towards zero, clamp to [minInt(U), maxInt(U)],
// and map all NaN values (quiet or signaling, either sign) to 0.
// ---------------------------------------------------------------------------

inline fn f32ToI32Chunk(comptime W: usize, v: @Vector(W, f32)) @Vector(W, i32) {
    @setFloatMode(.strict);
    const upper: @Vector(W, f32) = @splat(0x1p31);
    const cvt = if (W == 8) cvttPs2Dq256(v) else cvttPs2Dq128(v);
    const ge: @Vector(W, i32) = @bitCast(if (W == 8) nx.cmpPs256(upper, v, nx.cmp_le) else nx.cmpPs128(upper, v, nx.cmp_le));
    const ord: @Vector(W, i32) = @bitCast(if (W == 8) nx.cmpPs256(v, v, nx.cmp_ord) else nx.cmpPs128(v, v, nx.cmp_ord));
    return (cvt ^ ge) & ord;
}

inline fn f32ToU32Chunk(comptime W: usize, v: @Vector(W, f32)) @Vector(W, u32) {
    @setFloatMode(.strict);
    const x0 = if (W == 8) nx.maxPs256(v, @splat(0.0)) else nx.maxPs128(v, @splat(0.0));
    const c0 = if (W == 8) cvttPs2Dq256(x0) else cvttPs2Dq128(x0);
    const c1 = if (W == 8) cvttPs2Dq256(x0 - @as(F32x8, @splat(0x1p31))) else cvttPs2Dq128(x0 - @as(F32x4, @splat(0x1p31)));
    const ov: @Vector(W, u32) = @bitCast(if (W == 8) nx.cmpPs256(@splat(0x1p32), v, nx.cmp_le) else nx.cmpPs128(@splat(0x1p32), v, nx.cmp_le));
    const mid: @Vector(W, u32) = if (comptime (W == 8 and has_avx2) or (W == 4 and has_sse41))
        @bitCast(c0 | @max(c1, @as(@Vector(W, i32), @splat(0))))
    else
        @bitCast(c0 | (c1 & (c0 >> @splat(31))));
    return mid | ov;
}

inline fn f64ToI32Chunk(comptime W: usize, v: @Vector(W, f64)) @Vector(W, i32) {
    @setFloatMode(.strict);
    const upper: @Vector(W, f64) = @splat(0x1p31);
    const cvt: @Vector(W, i32) = if (W == 4) cvttPd2Dq256(v) else @shuffle(i32, cvttPd2Dq128(v), undefined, [2]i32{ 0, 1 });
    const ge_raw: @Vector(W * 2, i32) = @bitCast(if (W == 4) nx.cmpPd256(upper, v, nx.cmp_le) else nx.cmpPd128(upper, v, nx.cmp_le));
    const ord_raw: @Vector(W * 2, i32) = @bitCast(if (W == 4) nx.cmpPd256(v, v, nx.cmp_ord) else nx.cmpPd128(v, v, nx.cmp_ord));
    const even = comptime if (W == 4) [4]i32{ 0, 2, 4, 6 } else [2]i32{ 0, 2 };
    return (cvt ^ @shuffle(i32, ge_raw, undefined, even)) & @shuffle(i32, ord_raw, undefined, even);
}

inline fn f64ToU32Chunk(comptime W: usize, v: @Vector(W, f64)) @Vector(W, u32) {
    @setFloatMode(.strict);
    const cut = comptime iotaMask(W);
    const x0 = if (W == 4) nx.maxPd256(v, @splat(0.0)) else nx.maxPd128(v, @splat(0.0));
    const x1 = if (W == 4) nx.minPd256(x0, @splat(4294967295.0)) else nx.minPd128(x0, @splat(4294967295.0));
    const c0: @Vector(W, i32) = @shuffle(i32, if (W == 4) cvttPd2Dq256(x1) else cvttPd2Dq128(x1), undefined, cut);
    const x1s = x1 - @as(@Vector(W, f64), @splat(0x1p31));
    const c1: @Vector(W, i32) = @shuffle(i32, if (W == 4) cvttPd2Dq256(x1s) else cvttPd2Dq128(x1s), undefined, cut);
    return if (comptime has_sse41)
        @bitCast(c0 | @max(c1, @as(@Vector(W, i32), @splat(0))))
    else
        @bitCast(c0 | (c1 & (c0 >> @splat(31))));
}

// Prepare i32 lanes for saturating pack to small integer target U (u8/i8/u16/i16).
// MIN(max_f, v) returns max_f for v > max_f (incl. +Inf) and returns v for NaN, -Inf, <= max_f.
// Unsigned targets rely on cvtt(NaN or <0) < 0 saturating to 0 in PACKUSDW / PACKUSWB;
// signed targets AND with CMPORD(v, v) before cvtt so NaN maps to 0.
inline fn prepSmallI32(comptime T: type, comptime U: type, comptime W: usize, v: @Vector(W, T)) @Vector(if (T == f32) W else 4, i32) {
    @setFloatMode(.strict);
    const max_f: @Vector(W, T) = @splat(@floatFromInt(std.math.maxInt(U)));
    const x = if (T == f32)
        (if (W == 8) nx.minPs256(max_f, v) else nx.minPs128(max_f, v))
    else
        (if (W == 4) nx.minPd256(max_f, v) else nx.minPd128(max_f, v));
    const clean = if (comptime @typeInfo(U).int.signedness == .signed) blk: {
        const UB = @Vector(W, @Int(.unsigned, @bitSizeOf(T)));
        const ord = if (T == f32)
            (if (W == 8) nx.cmpPs256(v, v, nx.cmp_ord) else nx.cmpPs128(v, v, nx.cmp_ord))
        else
            (if (W == 4) nx.cmpPd256(v, v, nx.cmp_ord) else nx.cmpPd128(v, v, nx.cmp_ord));
        break :blk @as(@Vector(W, T), @bitCast(@as(UB, @bitCast(x)) & @as(UB, @bitCast(ord))));
    } else x;
    return if (T == f32)
        (if (W == 8) cvttPs2Dq256(clean) else cvttPs2Dq128(clean))
    else
        (if (W == 4) cvttPd2Dq256(clean) else cvttPd2Dq128(clean));
}

inline fn packSmall128(comptime U: type, comptime W: usize, a: I32x4, b: I32x4) @Vector(W, U) {
    const cut = comptime iotaMask(W);
    return switch (U) {
        i16 => @shuffle(i16, packssdw128(a, b), undefined, cut),
        u16 => @shuffle(u16, packusdw128(a, b), undefined, cut),
        i8 => blk: {
            const w = packssdw128(a, b);
            break :blk @shuffle(i8, packsswb128(w, w), undefined, cut);
        },
        u8 => blk: {
            const w = packssdw128(a, b);
            break :blk @shuffle(u8, packuswb128(w, w), undefined, cut);
        },
        else => unreachable,
    };
}

inline fn floatToSmallChunk(comptime T: type, comptime U: type, comptime W: usize, v: @Vector(W, T)) @Vector(W, U) {
    @setFloatMode(.strict);
    if (comptime U == u16 and !has_sse41) {
        const cut = comptime iotaMask(W);
        const x0 = if (T == f32) (if (W == 8) nx.maxPs256(v, @splat(0.0)) else nx.maxPs128(v, @splat(0.0))) else (if (W == 4) nx.maxPd256(v, @splat(0.0)) else nx.maxPd128(v, @splat(0.0)));
        const x1 = if (T == f32) (if (W == 8) nx.minPs256(x0, @splat(65535.0)) else nx.minPs128(x0, @splat(65535.0))) else (if (W == 4) nx.minPd256(x0, @splat(65535.0)) else nx.minPd128(x0, @splat(65535.0)));
        const raw = if (T == f32) (if (W == 8) cvttPs2Dq256(x1) else cvttPs2Dq128(x1)) else (if (W == 4) cvttPd2Dq256(x1) else cvttPd2Dq128(x1));
        const cvt: @Vector(W, u32) = @bitCast(if (T == f32) raw else @shuffle(i32, raw, undefined, cut));
        return @truncate(cvt);
    }
    const c = prepSmallI32(T, U, W, v);
    if (T == f32 and W == 8) {
        const lo: I32x4 = @shuffle(i32, c, undefined, [4]i32{ 0, 1, 2, 3 });
        const hi: I32x4 = @shuffle(i32, c, undefined, [4]i32{ 4, 5, 6, 7 });
        return packSmall128(U, 8, lo, hi);
    }
    return packSmall128(U, W, c, c);
}

inline fn f32ToSmallPair16(comptime U: type, a: F32x8, b: F32x8) @Vector(16, U) {
    @setFloatMode(.strict);
    const c0 = prepSmallI32(f32, U, 8, a);
    const c1 = prepSmallI32(f32, U, 8, b);
    if (U == i16 or U == u16) {
        const p: U64x4 = @bitCast(if (U == i16) packssdw256(c0, c1) else packusdw256(c0, c1));
        return @bitCast(@shuffle(u64, p, undefined, [4]i32{ 0, 2, 1, 3 }));
    }
    const w = packssdw256(c0, c1);
    const p: U32x8 = @bitCast(if (U == i8) packsswb256(w, w) else packuswb256(w, w));
    return @bitCast(@shuffle(u32, p, undefined, [4]i32{ 0, 4, 1, 5 }));
}

inline fn f32ToSmallQuad32(comptime U: type, a: F32x8, b: F32x8, c: F32x8, d: F32x8) @Vector(32, U) {
    @setFloatMode(.strict);
    const w0 = packssdw256(prepSmallI32(f32, U, 8, a), prepSmallI32(f32, U, 8, b));
    const w1 = packssdw256(prepSmallI32(f32, U, 8, c), prepSmallI32(f32, U, 8, d));
    const p: U32x8 = @bitCast(if (U == i8) packsswb256(w0, w1) else packuswb256(w0, w1));
    return @bitCast(@shuffle(u32, p, undefined, [8]i32{ 0, 4, 1, 5, 2, 6, 3, 7 }));
}

// Pure AVX2 f64 -> u64 via single-shift mantissa extraction (8 loop ops):
// Align implicit 1 to bit 63: mant64 = (bits << 11) | (1 << 63); shift right by 1086 - exp.
// For x0 < 1.0 (exp <= 1022), shift >= 64 yields 0 on x86 VPSRLVQ.
inline fn f64ToU64ChunkAvx2(comptime W: usize, v: @Vector(W, f64)) @Vector(W, u64) {
    @setFloatMode(.strict);
    const UV = @Vector(W, u64);
    const x0 = if (W == 4) nx.maxPd256(v, @splat(0.0)) else nx.maxPd128(v, @splat(0.0));
    const bits: UV = @bitCast(x0);
    const shift_r = @as(UV, @splat(1086)) -% (bits >> @splat(52));
    const mant64 = (bits << @splat(11)) | @as(UV, @splat(@as(u64, 1) << 63));
    const shifted = if (W == 4) psrlvQ256(mant64, shift_r) else psrlvQ128(mant64, shift_r);
    const ov: UV = @bitCast(if (W == 4) nx.cmpPd256(@splat(0x1p64), v, nx.cmp_le) else nx.cmpPd128(@splat(0x1p64), v, nx.cmp_le));
    return shifted | ov;
}

// Pure AVX2 256-bit f64 -> i64 via single-shift mantissa extraction (12 loop ops).
// MIN(2^63, |v|) clamps |v| >= 2^63 (incl. +-Inf) to 2^63 while leaving |v| < 2^63
// and NaN (exp == 2047) untouched. For NaN, shift_r = 1086 -% 2047 >= 64 so VPSRLVQ
// returns mag = 0, ge63 = 0, and (0 ^ sign) -% sign = 0 without CMPORD or BLENDV.
// For |v| >= 2^63, mag = 2^63: negative yields minInt(i64) directly; positive adds ge63 (-1) -> maxInt(i64).
inline fn f64ToI64ChunkAvx2(v: F64x4) I64x4 {
    @setFloatMode(.strict);
    const k_sign: U64x4 = @splat(@as(u64, 1) << 63);
    const bits: U64x4 = @bitCast(v);
    const abs_v: F64x4 = @bitCast(bits & ~k_sign);
    const x: U64x4 = @bitCast(nx.minPd256(@splat(0x1p63), abs_v));
    const shift_r = @as(U64x4, @splat(1086)) -% (x >> @splat(52));
    const mag = psrlvQ256((x << @splat(11)) | k_sign, shift_r);
    const sign = mask64(4, @as(I64x4, @splat(0)) > @as(I64x4, @bitCast(bits)));
    const ge63: U64x4 = @bitCast(nx.cmpPd256(@splat(0x1p63), v, nx.cmp_le));
    return @bitCast(((mag ^ sign) -% sign) +% ge63);
}

inline fn f64ToI64ChunkSse(comptime W: usize, v: @Vector(W, f64)) @Vector(W, i64) {
    @setFloatMode(.strict);
    const cvt = cvttSd2Si64Chunk(W, v);
    const ge: @Vector(W, i64) = @bitCast(if (W == 4) nx.cmpPd256(@splat(0x1p63), v, nx.cmp_le) else nx.cmpPd128(@splat(0x1p63), v, nx.cmp_le));
    const ord: @Vector(W, i64) = @bitCast(if (W == 4) nx.cmpPd256(v, v, nx.cmp_ord) else nx.cmpPd128(v, v, nx.cmp_ord));
    return (cvt ^ ge) & ord;
}

inline fn f64ToU64ChunkSse(comptime W: usize, v: @Vector(W, f64)) @Vector(W, u64) {
    @setFloatMode(.strict);
    const UV = @Vector(W, u64);
    const FV = @Vector(W, f64);
    const x0 = if (W == 4) nx.maxPd256(v, @splat(0.0)) else nx.maxPd128(v, @splat(0.0));
    const ge63: UV = @bitCast(if (W == 4) nx.cmpPd256(@splat(0x1p63), x0, nx.cmp_le) else nx.cmpPd128(@splat(0x1p63), x0, nx.cmp_le));
    const p63_bits: UV = @splat(@bitCast(@as(f64, 0x1p63)));
    const cvt: UV = @bitCast(cvttSd2Si64Chunk(W, x0 - @as(FV, @bitCast(ge63 & p63_bits))));
    const ov: UV = @bitCast(if (W == 4) nx.cmpPd256(@splat(0x1p64), v, nx.cmp_le) else nx.cmpPd128(@splat(0x1p64), v, nx.cmp_le));
    return (cvt ^ (ge63 & @as(UV, @splat(@as(u64, 1) << 63)))) | ov;
}

inline fn floatToIntSatChunk(comptime T: type, comptime U: type, comptime W: usize, v: @Vector(W, T)) @Vector(W, U) {
    if (T == f32) {
        return switch (U) {
            i32 => f32ToI32Chunk(W, v),
            u32 => f32ToU32Chunk(W, v),
            u8, i8, u16, i16 => floatToSmallChunk(f32, U, W, v),
            i64 => if (comptime has_avx2 and W == 4) f64ToI64ChunkAvx2(@floatCast(v)) else f64ToI64ChunkSse(W, @floatCast(v)),
            u64 => if (comptime has_avx2) f64ToU64ChunkAvx2(W, @floatCast(v)) else f64ToU64ChunkSse(W, @floatCast(v)),
            else => unreachable,
        };
    }
    return switch (U) {
        i32 => f64ToI32Chunk(W, v),
        u32 => f64ToU32Chunk(W, v),
        u8, i8, u16, i16 => floatToSmallChunk(f64, U, W, v),
        i64 => if (comptime has_avx2 and W == 4) f64ToI64ChunkAvx2(v) else f64ToI64ChunkSse(W, v),
        u64 => if (comptime has_avx2) f64ToU64ChunkAvx2(W, v) else f64ToU64ChunkSse(W, v),
        else => unreachable,
    };
}

pub fn supportsFloatToIntSat(comptime T: type, comptime U: type, comptime N: usize) bool {
    if (!has_sse2) return false;
    if (U != u8 and U != i8 and U != u16 and U != i16 and U != u32 and U != i32 and U != u64 and U != i64) return false;
    return (T == f32 and N >= 4) or (T == f64 and N >= 2);
}

pub inline fn floatToIntSat(comptime T: type, comptime U: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, U) {
    @setFloatMode(.strict);
    if (T == f32) {
        if (comptime (U == u8 or U == i8) and has_avx2 and N >= 32) {
            const chunks: [N / 32][4]F32x8 = @bitCast(value);
            var out: [N / 32]@Vector(32, U) = undefined;
            inline for (0..N / 32) |i| out[i] = f32ToSmallQuad32(U, chunks[i][0], chunks[i][1], chunks[i][2], chunks[i][3]);
            return @bitCast(out);
        }
        if (comptime (U == u8 or U == i8 or U == u16 or U == i16) and has_avx2 and N >= 16) {
            const chunks: [N / 16][2]F32x8 = @bitCast(value);
            var out: [N / 16]@Vector(16, U) = undefined;
            inline for (0..N / 16) |i| out[i] = f32ToSmallPair16(U, chunks[i][0], chunks[i][1]);
            return @bitCast(out);
        }
    }
    if (T == f64) {
        if (comptime (U == u8 or U == i8) and has_avx and N >= 16) {
            const chunks: [N / 16][4]F64x4 = @bitCast(value);
            var out: [N / 16]@Vector(16, U) = undefined;
            inline for (0..N / 16) |i| {
                const w0 = packssdw128(prepSmallI32(f64, U, 4, chunks[i][0]), prepSmallI32(f64, U, 4, chunks[i][1]));
                const w1 = packssdw128(prepSmallI32(f64, U, 4, chunks[i][2]), prepSmallI32(f64, U, 4, chunks[i][3]));
                out[i] = if (U == i8) packsswb128(w0, w1) else packuswb128(w0, w1);
            }
            return @bitCast(out);
        }
        if (comptime (U == u8 or U == i8 or U == u16 or U == i16) and has_avx and (U != u16 or has_sse41) and N >= 8) {
            const chunks: [N / 8][2]F64x4 = @bitCast(value);
            var out: [N / 8]@Vector(8, U) = undefined;
            inline for (0..N / 8) |i| out[i] = packSmall128(U, 8, prepSmallI32(f64, U, 4, chunks[i][0]), prepSmallI32(f64, U, 4, chunks[i][1]));
            return @bitCast(out);
        }
    }
    const W: usize = if (T == f32 and (U == u64 or U == i64))
        (if (comptime has_avx2 or (has_avx and N >= 4)) 4 else 2)
    else if (T == f32)
        (if (comptime has_avx and N >= 8) 8 else 4)
    else
        (if (comptime has_avx and N >= 4) 4 else 2);
    if (N == W) return floatToIntSatChunk(T, U, W, value);
    const chunks: [N / W]@Vector(W, T) = @bitCast(value);
    var out: [N / W]@Vector(W, U) = undefined;
    inline for (0..N / W) |i| out[i] = floatToIntSatChunk(T, U, W, chunks[i]);
    return @bitCast(out);
}

// ---------------------------------------------------------------------------
// intToFloat (SSE2 / SSE4.1 / AVX2)
// 100% bit-exact IEEE-754 round-to-nearest-even matching @floatFromInt.
// ---------------------------------------------------------------------------

inline fn blendLow32WithExp52(comptime W: usize, bits: @Vector(W, u64)) @Vector(W, f64) {
    if (comptime W == 4 and has_avx2) {
        const k52: U32x8 = @splat(0x4330_0000);
        const b32: U32x8 = @bitCast(bits);
        return @bitCast(@shuffle(u32, b32, k52, [8]i32{ 0, ~@as(i32, 1), 2, ~@as(i32, 3), 4, ~@as(i32, 5), 6, ~@as(i32, 7) }));
    }
    if (comptime W == 2 and has_sse41) {
        const k52: U16x8 = @bitCast(@as(U32x4, @splat(0x4330_0000)));
        const b16: U16x8 = @bitCast(bits);
        return @bitCast(@shuffle(u16, b16, k52, [8]i32{ 0, 1, ~@as(i32, 2), ~@as(i32, 3), 4, 5, ~@as(i32, 6), ~@as(i32, 7) }));
    }
    const UV = @Vector(W, u64);
    return @bitCast((bits & @as(UV, @splat(0xFFFF_FFFF))) | @as(UV, @splat(0x4330_0000_0000_0000)));
}

// Exact IEEE-754 i64/u64 -> f64 (5 loop ops on AVX2):
//   hi_adj = ((hi ^ bias_hi) | 2^84) - (2^84 + bias_hi_val + 2^52) = hi_val * 2^32 - 2^52
//   lo_biased = 2^52 + lo
// Both addends are exact in f64; their sum performs a single IEEE-754 round-to-nearest-even.
inline fn int64ToF64Chunk(comptime T: type, comptime W: usize, v: @Vector(W, T)) @Vector(W, f64) {
    @setFloatMode(.strict);
    const UV = @Vector(W, u64);
    const FV = @Vector(W, f64);
    const bits: UV = @bitCast(v);
    const lo_biased = blendLow32WithExp52(W, bits);
    const hi = bits >> @splat(32);
    const hi_biased: FV = @bitCast(if (T == u64)
        hi | @as(UV, @splat(0x4530_0000_0000_0000))
    else
        hi ^ @as(UV, @splat(0x4530_0000_8000_0000)));
    const k_bias: FV = @bitCast(@as(UV, @splat(if (T == u64) 0x4530_0000_0010_0000 else 0x4530_0000_8010_0000)));
    return (hi_biased - k_bias) + lo_biased;
}

// Exact IEEE-754 u64 -> f32 with zero double rounding (round-to-odd collapse).
// For v < 2^53, v is exact in f64 so f32(f64(v)) rounds once.
// For v >= 2^53, collapsing bits [10..0] into a sticky bit at bit 11 yields a multiple
// of 2^11 (< 2^64) that is exact in f64 and lies in the same open interval between
// f32 halfway ties (multiples of 2^29) as v, guaranteeing identical single-rounded f32.
inline fn u64ToF32ChunkAvx2(v: U64x4) F32x4 {
    @setFloatMode(.strict);
    const hi_biased: F64x4 = @bitCast((v >> @splat(32)) | @as(U64x4, @splat(0x4530_0000_0000_0000)));
    const hi_adj = hi_biased - @as(F64x4, @bitCast(@as(U64x4, @splat(0x4530_0000_0010_0000))));
    const k7ff: U64x4 = @splat(0x7FF);
    const v_big = (v | ((v & k7ff) +% k7ff)) & ~k7ff;
    const small = mask64(4, (v >> @splat(53)) == @as(U64x4, @splat(0)));
    const lo_clean: U64x4 = @bitCast(nx.blendvPd256(@bitCast(v_big), @bitCast(v), @bitCast(small)));
    return @floatCast(hi_adj + blendLow32WithExp52(4, lo_clean));
}

pub fn supportsIntToFloat(comptime T: type, comptime U: type, comptime N: usize) bool {
    if (!has_sse2) return false;
    // u32->f32, u32->f64, and i64->f32 already lower to optimal sequences in LLVM
    // across both P-cores and E-cores; accelerate i64/u64->f64 and AVX2 u64->f32.
    return (T == i64 and U == f64 and has_avx2 and N >= 4) or
        (T == u64 and U == f64 and has_sse41 and N >= 2) or
        (T == u64 and U == f32 and has_avx2 and N >= 4);
}

pub inline fn intToFloat(comptime T: type, comptime U: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, U) {
    @setFloatMode(.strict);
    if (T == u64 and U == f32) {
        if (N == 4) return u64ToF32ChunkAvx2(value);
        const chunks: [N / 4]U64x4 = @bitCast(value);
        var out: [N / 4]F32x4 = undefined;
        inline for (0..N / 4) |i| out[i] = u64ToF32ChunkAvx2(chunks[i]);
        return @bitCast(out);
    }
    const W: usize = if (comptime has_avx2 and N >= 4) 4 else 2;
    if (N == W) return int64ToF64Chunk(T, W, value);
    const chunks: [N / W]@Vector(W, T) = @bitCast(value);
    var out: [N / W]@Vector(W, f64) = undefined;
    inline for (0..N / W) |i| out[i] = int64ToF64Chunk(T, W, chunks[i]);
    return @bitCast(out);
}
