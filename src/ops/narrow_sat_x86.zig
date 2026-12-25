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
// narrowSat (SSE2 / SSE4.1 / AVX2)
// Pure 32-bit / 16-bit / 8-bit SIMD saturating integer narrowing.
// ---------------------------------------------------------------------------

inline fn padMask(comptime dst_n: usize, comptime src_n: usize) [dst_n]i32 {
    var m: [dst_n]i32 = undefined;
    for (&m, 0..) |*slot, i| slot.* = @intCast(i % src_n);
    return m;
}

// SSE2-safe clamp of u16 lanes for PACKUSWB / PACKSSWB:
// PMINUB with 0x01ff leaves lo_byte untouched and clamps hi_byte to 0..1,
// mapping 0..255 -> 0..255 and 256..65535 -> 256..511 (positive i16 >= 256).
inline fn u16ClampForPack8Sse2(v: U16x8) I16x8 {
    const k: U8x16 = @bitCast(@as(U16x8, @splat(0x01ff)));
    return @bitCast(@min(@as(U8x16, @bitCast(v)), k));
}

// SSE2-safe clamp of u32 lanes for PACKSSDW:
// PMINUB with 0x01ff_ffff leaves bytes 0..2 untouched and clamps byte 3 to 0..1,
// mapping 0..16777215 -> 0..16777215 and >= 16777216 -> 16777216..33554431 (positive i32 > 65535).
inline fn u32ClampForPack4Sse2(v: U32x4) I32x4 {
    const k: U8x16 = @bitCast(@as(U32x4, @splat(0x01ff_ffff)));
    return @bitCast(@min(@as(U8x16, @bitCast(v)), k));
}

// SSE2-safe i32 -> u16 saturation for two 4-lane i32 chunks:
// PMAXSW with 0x8001_8000 leaves lo16 untouched (-32768 is minInt(i16)) and clamps
// hi16 == -32768 up to -32767 so subtracting 32768 never underflows i32.
inline fn i32PairToU16x8Sse2(a: I32x4, b: I32x4) U16x8 {
    const k_min: I16x8 = @bitCast(@as(U32x4, @splat(0x8001_8000)));
    const k_bias: I32x4 = @splat(-32768);
    const a_safe: I32x4 = @bitCast(@max(@as(I16x8, @bitCast(a)), k_min));
    const b_safe: I32x4 = @bitCast(@max(@as(I16x8, @bitCast(b)), k_min));
    const packed_s16: U16x8 = @bitCast(packssdw128(a_safe +% k_bias, b_safe +% k_bias));
    return packed_s16 ^ @as(U16x8, @splat(0x8000));
}

// SSE2-safe u32 (already clamped to non-negative i32 in [0, 0x01ff_ffff]) -> u16 saturation.
inline fn u32ClampedPairToU16x8Sse2(a: I32x4, b: I32x4) U16x8 {
    const k_bias: I32x4 = @splat(-32768);
    const packed_s16: U16x8 = @bitCast(packssdw128(a +% k_bias, b +% k_bias));
    return packed_s16 ^ @as(U16x8, @splat(0x8000));
}

inline fn packI32Pair(comptime U: type, comptime W: usize, a: I32x4, b: I32x4) @Vector(W, U) {
    const cut = comptime iotaMask(W);
    return switch (U) {
        i16 => @shuffle(i16, packssdw128(a, b), undefined, cut),
        u16 => if (comptime has_sse41)
            @shuffle(u16, packusdw128(a, b), undefined, cut)
        else
            @shuffle(u16, i32PairToU16x8Sse2(a, b), undefined, cut),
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

inline fn packU32ClampedPair(comptime U: type, comptime W: usize, a: I32x4, b: I32x4) @Vector(W, U) {
    const cut = comptime iotaMask(W);
    return switch (U) {
        i16 => @shuffle(i16, packssdw128(a, b), undefined, cut),
        u16 => if (comptime has_sse41)
            @shuffle(u16, packusdw128(a, b), undefined, cut)
        else
            @shuffle(u16, u32ClampedPairToU16x8Sse2(a, b), undefined, cut),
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

inline fn deinterleave64x4(comptime T: type, v: @Vector(4, T)) struct { lo: I32x4, hi: I32x4 } {
    const halves: [2]I32x4 = @bitCast(v);
    return .{
        .lo = @shuffle(i32, halves[0], halves[1], [4]i32{ 0, 2, ~@as(i32, 0), ~@as(i32, 2) }),
        .hi = @shuffle(i32, halves[0], halves[1], [4]i32{ 1, 3, ~@as(i32, 1), ~@as(i32, 3) }),
    };
}

inline fn deinterleave64x2(comptime T: type, v: @Vector(2, T)) struct { lo: I32x4, hi: I32x4 } {
    const d32: I32x4 = @bitCast(v);
    return .{
        .lo = @shuffle(i32, d32, undefined, [4]i32{ 0, 2, 0, 2 }),
        .hi = @shuffle(i32, d32, undefined, [4]i32{ 1, 3, 1, 3 }),
    };
}

inline fn u64DeintToU32x4(lo32: I32x4, hi32: I32x4) U32x4 {
    const u_lo: U32x4 = @bitCast(lo32);
    const hi_nz: U32x4 = @bitCast(@select(i32, hi32 != @as(I32x4, @splat(0)), @as(I32x4, @splat(-1)), @as(I32x4, @splat(0))));
    return u_lo | hi_nz;
}

inline fn u64DeintToI32x4(lo32: I32x4, hi32: I32x4) I32x4 {
    if (comptime has_sse41) {
        const u_lo: U32x4 = @bitCast(lo32);
        const k_max: I32x4 = @splat(0x7fff_ffff);
        const lo_clamped: I32x4 = @intCast(@min(u_lo, @as(U32x4, @bitCast(k_max))));
        const eq0 = keepI32x4(@select(i32, hi32 == @as(I32x4, @splat(0)), @as(I32x4, @splat(-1)), @as(I32x4, @splat(0))));
        return lo_clamped | (~eq0 & k_max);
    }
    const sat_u32 = u64DeintToU32x4(lo32, hi32);
    const neg: U32x4 = @bitCast(@as(I32x4, @bitCast(sat_u32)) >> @splat(31));
    return @bitCast((sat_u32 | neg) & @as(U32x4, @splat(0x7fff_ffff)));
}

inline fn u64DeintToPackI32x4(lo32: I32x4, hi32: I32x4) I32x4 {
    if (comptime has_sse41) {
        return u64DeintToI32x4(lo32, hi32);
    }
    return u32ClampForPack4Sse2(u64DeintToU32x4(lo32, hi32));
}

inline fn i64DeintToU32x4(lo32: I32x4, hi32: I32x4) U32x4 {
    const sign_hi = hi32 >> @splat(31);
    const pos_hi = @select(i32, hi32 > @as(I32x4, @splat(0)), @as(I32x4, @splat(-1)), @as(I32x4, @splat(0)));
    return @bitCast((lo32 & ~sign_hi) | pos_hi);
}

inline fn keepI32x4(v: I32x4) I32x4 {
    return asm (""
        : [out] "=x" (-> I32x4),
        : [in] "0" (v),
    );
}

inline fn i64DeintToI32x4(lo32: I32x4, hi32: I32x4) I32x4 {
    const sign_lo = lo32 >> @splat(31);
    const sign_hi = keepI32x4(hi32 >> @splat(31));
    const sat_val = sign_hi ^ @as(I32x4, @splat(0x7fff_ffff));
    return @select(i32, hi32 == sign_lo, lo32, sat_val);
}

inline fn i64DeintToPackI32x4(comptime U: type, lo32: I32x4, hi32: I32x4) I32x4 {
    if (comptime !has_sse41 and (U == u16 or U == u8)) {
        return u32ClampForPack4Sse2(i64DeintToU32x4(lo32, hi32));
    }
    return i64DeintToI32x4(lo32, hi32);
}

inline fn narrow64Chunk4(comptime T: type, comptime U: type, v: @Vector(4, T)) @Vector(4, U) {
    const d = deinterleave64x4(T, v);
    if (T == u64) {
        if (U == u32) return u64DeintToU32x4(d.lo, d.hi);
        if (U == i32) return u64DeintToI32x4(d.lo, d.hi);
        const c = u64DeintToPackI32x4(d.lo, d.hi);
        return packU32ClampedPair(U, 4, c, c);
    }
    if (U == u32) return i64DeintToU32x4(d.lo, d.hi);
    if (U == i32) return i64DeintToI32x4(d.lo, d.hi);
    const c = i64DeintToPackI32x4(U, d.lo, d.hi);
    return packU32ClampedPair(U, 4, c, c);
}

inline fn narrow64Pair8(comptime T: type, comptime U: type, a: @Vector(4, T), b: @Vector(4, T)) @Vector(8, U) {
    if (U == u32 or U == i32) {
        return std.simd.join(narrow64Chunk4(T, U, a), narrow64Chunk4(T, U, b));
    }
    const da = deinterleave64x4(T, a);
    const db = deinterleave64x4(T, b);
    if (T == u64) {
        const ca = u64DeintToPackI32x4(da.lo, da.hi);
        const cb = u64DeintToPackI32x4(db.lo, db.hi);
        return packU32ClampedPair(U, 8, ca, cb);
    }
    const ca = i64DeintToPackI32x4(U, da.lo, da.hi);
    const cb = i64DeintToPackI32x4(U, db.lo, db.hi);
    return packU32ClampedPair(U, 8, ca, cb);
}

pub fn supportsNarrowSat(comptime T: type, comptime U: type, comptime N: usize) bool {
    if (!has_sse2 or N < 2) return false;
    if (T == u64 or T == i64) return true;
    if (T == u16) return true;
    if (T == u32) return true;
    if (!has_sse41 and T == i32 and U == u16) return true;
    return false;
}

inline fn u16PairToI8x16(a: U16x8, b: U16x8) I8x16 {
    const packed_u8: U8x16 = @bitCast(packsswb128(@bitCast(a), @bitCast(b)));
    return @intCast(@min(packed_u8, @as(U8x16, @splat(0x7f))));
}

inline fn u32PairToI16x8Sse41(a: U32x4, b: U32x4) I16x8 {
    const packed_u16: U16x8 = @bitCast(packssdw128(@bitCast(a), @bitCast(b)));
    return @intCast(@min(packed_u16, @as(U16x8, @splat(0x7fff))));
}

pub inline fn narrowSat(comptime T: type, comptime U: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, U) {
    if (T == u64 or T == i64) {
        if (N == 2) {
            const d = deinterleave64x2(T, value);
            if (T == u64) {
                if (U == u32) return @shuffle(u32, u64DeintToU32x4(d.lo, d.hi), undefined, [2]i32{ 0, 1 });
                if (U == i32) return @shuffle(i32, u64DeintToI32x4(d.lo, d.hi), undefined, [2]i32{ 0, 1 });
                const c = u64DeintToPackI32x4(d.lo, d.hi);
                return packU32ClampedPair(U, 2, c, c);
            }
            if (U == u32) return @shuffle(u32, i64DeintToU32x4(d.lo, d.hi), undefined, [2]i32{ 0, 1 });
            if (U == i32) return @shuffle(i32, i64DeintToI32x4(d.lo, d.hi), undefined, [2]i32{ 0, 1 });
            const c = i64DeintToPackI32x4(U, d.lo, d.hi);
            return packU32ClampedPair(U, 2, c, c);
        }
        if (N == 4) return narrow64Chunk4(T, U, value);
        if (comptime (U == u8 or U == i8) and N >= 16) {
            const chunks: [N / 16][4]@Vector(4, T) = @bitCast(value);
            var out: [N / 16]@Vector(16, U) = undefined;
            inline for (0..N / 16) |i| {
                const d0 = deinterleave64x4(T, chunks[i][0]);
                const d1 = deinterleave64x4(T, chunks[i][1]);
                const d2 = deinterleave64x4(T, chunks[i][2]);
                const d3 = deinterleave64x4(T, chunks[i][3]);
                const c0 = if (T == u64) u64DeintToPackI32x4(d0.lo, d0.hi) else i64DeintToPackI32x4(U, d0.lo, d0.hi);
                const c1 = if (T == u64) u64DeintToPackI32x4(d1.lo, d1.hi) else i64DeintToPackI32x4(U, d1.lo, d1.hi);
                const c2 = if (T == u64) u64DeintToPackI32x4(d2.lo, d2.hi) else i64DeintToPackI32x4(U, d2.lo, d2.hi);
                const c3 = if (T == u64) u64DeintToPackI32x4(d3.lo, d3.hi) else i64DeintToPackI32x4(U, d3.lo, d3.hi);
                const w0 = packssdw128(c0, c1);
                const w1 = packssdw128(c2, c3);
                out[i] = if (U == i8) packsswb128(w0, w1) else packuswb128(w0, w1);
            }
            return @bitCast(out);
        }
        const pairs: [N / 8][2]@Vector(4, T) = @bitCast(value);
        var out: [N / 8]@Vector(8, U) = undefined;
        inline for (0..N / 8) |i| out[i] = narrow64Pair8(T, U, pairs[i][0], pairs[i][1]);
        return @bitCast(out);
    }

    if (T == u16) {
        if (N < 8) {
            const padded = @shuffle(u16, value, undefined, padMask(8, N));
            const p = if (U == i8) u16PairToI8x16(padded, padded) else packuswb128(u16ClampForPack8Sse2(padded), u16ClampForPack8Sse2(padded));
            return @shuffle(U, p, undefined, iotaMask(N));
        }
        if (N == 8) {
            const p = if (U == i8) u16PairToI8x16(value, value) else packuswb128(u16ClampForPack8Sse2(value), u16ClampForPack8Sse2(value));
            return @shuffle(U, p, undefined, iotaMask(8));
        }
        const pairs: [N / 16][2]U16x8 = @bitCast(value);
        var out: [N / 16]@Vector(16, U) = undefined;
        inline for (0..N / 16) |i| {
            out[i] = if (U == i8)
                u16PairToI8x16(pairs[i][0], pairs[i][1])
            else
                packuswb128(u16ClampForPack8Sse2(pairs[i][0]), u16ClampForPack8Sse2(pairs[i][1]));
        }
        return @bitCast(out);
    }

    if (T == i32) {
        // SSE2 i32 -> u16
        if (N == 2) {
            const padded = @shuffle(i32, value, undefined, [4]i32{ 0, 1, 0, 1 });
            return @shuffle(u16, i32PairToU16x8Sse2(padded, padded), undefined, [2]i32{ 0, 1 });
        }
        if (N == 4) {
            return @shuffle(u16, i32PairToU16x8Sse2(value, value), undefined, [4]i32{ 0, 1, 2, 3 });
        }
        const pairs: [N / 8][2]I32x4 = @bitCast(value);
        var out: [N / 8]U16x8 = undefined;
        inline for (0..N / 8) |i| out[i] = i32PairToU16x8Sse2(pairs[i][0], pairs[i][1]);
        return @bitCast(out);
    }

    // u32 -> u16, i16, u8, i8
    if (N == 2) {
        const padded = @shuffle(u32, value, undefined, [4]i32{ 0, 1, 0, 1 });
        if (comptime has_sse41 and U == i16) {
            return @shuffle(i16, u32PairToI16x8Sse41(padded, padded), undefined, [2]i32{ 0, 1 });
        }
        const c = u32ClampForPack4Sse2(padded);
        return packU32ClampedPair(U, 2, c, c);
    }
    if (N == 4) {
        if (comptime has_sse41 and U == i16) {
            return @shuffle(i16, u32PairToI16x8Sse41(value, value), undefined, [4]i32{ 0, 1, 2, 3 });
        }
        const c = u32ClampForPack4Sse2(value);
        return packU32ClampedPair(U, 4, c, c);
    }
    if (comptime (U == u8 or U == i8) and N >= 16) {
        const quads: [N / 16][4]U32x4 = @bitCast(value);
        var out: [N / 16]@Vector(16, U) = undefined;
        inline for (0..N / 16) |i| {
            const w0 = packssdw128(u32ClampForPack4Sse2(quads[i][0]), u32ClampForPack4Sse2(quads[i][1]));
            const w1 = packssdw128(u32ClampForPack4Sse2(quads[i][2]), u32ClampForPack4Sse2(quads[i][3]));
            out[i] = if (U == i8) packsswb128(w0, w1) else packuswb128(w0, w1);
        }
        return @bitCast(out);
    }
    const pairs: [N / 8][2]U32x4 = @bitCast(value);
    var out: [N / 8]@Vector(8, U) = undefined;
    inline for (0..N / 8) |i| {
        if (comptime has_sse41 and U == i16) {
            out[i] = u32PairToI16x8Sse41(pairs[i][0], pairs[i][1]);
        } else {
            out[i] = packU32ClampedPair(U, 8, u32ClampForPack4Sse2(pairs[i][0]), u32ClampForPack4Sse2(pairs[i][1]));
        }
    }
    return @bitCast(out);
}
