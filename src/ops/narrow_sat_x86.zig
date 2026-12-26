//! Pure 128-bit / 256-bit x86 SIMD saturating integer narrowing (SSE2 / SSE4.1 / AVX2).
const nx = @import("numeric_x86.zig");
const ns64 = @import("narrow_sat64_x86.zig");

const has_sse2 = nx.has_sse2;
const has_sse41 = nx.has_sse41;
const has_avx2 = nx.has_avx2;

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
const U64x4 = @Vector(4, u64);

pub inline fn packssdw128(a: I32x4, b: I32x4) I16x8 {
    return @extern(*const fn (I32x4, I32x4) callconv(.c) I16x8, .{ .name = "llvm.x86.sse2.packssdw.128" })(a, b);
}
pub inline fn packssdw256(a: I32x8, b: I32x8) I16x16 {
    return @extern(*const fn (I32x8, I32x8) callconv(.c) I16x16, .{ .name = "llvm.x86.avx2.packssdw" })(a, b);
}
pub inline fn packusdw128(a: I32x4, b: I32x4) U16x8 {
    return @extern(*const fn (I32x4, I32x4) callconv(.c) U16x8, .{ .name = "llvm.x86.sse41.packusdw" })(a, b);
}
pub inline fn packusdw256(a: I32x8, b: I32x8) U16x16 {
    return @extern(*const fn (I32x8, I32x8) callconv(.c) U16x16, .{ .name = "llvm.x86.avx2.packusdw" })(a, b);
}
pub inline fn packsswb128(a: I16x8, b: I16x8) I8x16 {
    return @extern(*const fn (I16x8, I16x8) callconv(.c) I8x16, .{ .name = "llvm.x86.sse2.packsswb.128" })(a, b);
}
pub inline fn packsswb256(a: I16x16, b: I16x16) I8x32 {
    return @extern(*const fn (I16x16, I16x16) callconv(.c) I8x32, .{ .name = "llvm.x86.avx2.packsswb" })(a, b);
}
pub inline fn packuswb128(a: I16x8, b: I16x8) U8x16 {
    return @extern(*const fn (I16x8, I16x8) callconv(.c) U8x16, .{ .name = "llvm.x86.sse2.packuswb.128" })(a, b);
}
pub inline fn packuswb256(a: I16x16, b: I16x16) U8x32 {
    return @extern(*const fn (I16x16, I16x16) callconv(.c) U8x32, .{ .name = "llvm.x86.avx2.packuswb" })(a, b);
}

inline fn iotaMask(comptime W: usize) [W]i32 {
    var m: [W]i32 = undefined;
    for (&m, 0..) |*slot, i| slot.* = @intCast(i);
    return m;
}

inline fn padMask(comptime dst_n: usize, comptime src_n: usize) [dst_n]i32 {
    var m: [dst_n]i32 = undefined;
    for (&m, 0..) |*slot, i| slot.* = @intCast(i % src_n);
    return m;
}

/// Restores sequential order after a single AVX2 256-bit lane-local pack (`vpermq $0xd8`).
inline fn permQ0213(comptime V: type, v: V) V {
    return @bitCast(@shuffle(u64, @as(U64x4, @bitCast(v)), undefined, [4]i32{ 0, 2, 1, 3 }));
}

/// Restores sequential order after two chained AVX2 256-bit packs (`vpermd [0,4,1,5,2,6,3,7]`).
inline fn permDword4x(comptime V: type, v: V) V {
    return @bitCast(@shuffle(u32, @as(U32x8, @bitCast(v)), undefined, [8]i32{ 0, 4, 1, 5, 2, 6, 3, 7 }));
}

// PMINUB with 0x01ff clamps u16 >= 256 into 256..511 (positive i16 > 255).
inline fn u16ClampForPack8Sse2(v: U16x8) I16x8 {
    const k: U8x16 = @bitCast(@as(U16x8, @splat(0x01ff)));
    return @bitCast(@min(@as(U8x16, @bitCast(v)), k));
}

inline fn u16ClampForPack16Avx2(v: U16x16) I16x16 {
    const k: U8x32 = @bitCast(@as(U16x16, @splat(0x01ff)));
    return @bitCast(@min(@as(U8x32, @bitCast(v)), k));
}

// PMINUB with 0x01ff_ffff clamps u32 >= 2^24 into positive i32 > 65535.
pub inline fn u32ClampForPack4Sse2(v: U32x4) I32x4 {
    const k: U8x16 = @bitCast(@as(U32x4, @splat(0x01ff_ffff)));
    return @bitCast(@min(@as(U8x16, @bitCast(v)), k));
}

inline fn u32ClampForPack8Avx2(v: U32x8) I32x8 {
    const k: U8x32 = @bitCast(@as(U32x8, @splat(0x01ff_ffff)));
    return @bitCast(@min(@as(U8x32, @bitCast(v)), k));
}

inline fn i32PairToU16x8Sse2(a: I32x4, b: I32x4) U16x8 {
    const k_min: I16x8 = @bitCast(@as(U32x4, @splat(0x8001_8000)));
    const k_bias: I32x4 = @splat(-32768);
    const a_safe: I32x4 = @bitCast(@max(@as(I16x8, @bitCast(a)), k_min));
    const b_safe: I32x4 = @bitCast(@max(@as(I16x8, @bitCast(b)), k_min));
    const packed_s16: U16x8 = @bitCast(packssdw128(a_safe +% k_bias, b_safe +% k_bias));
    return packed_s16 ^ @as(U16x8, @splat(0x8000));
}

inline fn u32ClampedPairToU16x8Sse2(a: I32x4, b: I32x4) U16x8 {
    const k_bias: I32x4 = @splat(-32768);
    const packed_s16: U16x8 = @bitCast(packssdw128(a +% k_bias, b +% k_bias));
    return packed_s16 ^ @as(U16x8, @splat(0x8000));
}

inline fn u16PairToI8x16(a: U16x8, b: U16x8) I8x16 {
    const packed_u8: U8x16 = @bitCast(packsswb128(@bitCast(a), @bitCast(b)));
    return @intCast(@min(packed_u8, @as(U8x16, @splat(0x7f))));
}

inline fn u16PairToI8x32Avx2(a: U16x16, b: U16x16) I8x32 {
    const packed_u8: U8x32 = @bitCast(packsswb256(@bitCast(a), @bitCast(b)));
    return permQ0213(I8x32, @intCast(@min(packed_u8, @as(U8x32, @splat(0x7f)))));
}

inline fn u32PairToI16x8Sse41(a: U32x4, b: U32x4) I16x8 {
    const packed_u16: U16x8 = @bitCast(packssdw128(@bitCast(a), @bitCast(b)));
    return @intCast(@min(packed_u16, @as(U16x8, @splat(0x7fff))));
}

inline fn u32PairToI16x16Avx2(a: U32x8, b: U32x8) I16x16 {
    const packed_u16: U16x16 = @bitCast(packssdw256(@bitCast(a), @bitCast(b)));
    return permQ0213(I16x16, @intCast(@min(packed_u16, @as(U16x16, @splat(0x7fff)))));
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

pub inline fn packU32ClampedPair(comptime U: type, comptime W: usize, a: I32x4, b: I32x4) @Vector(W, U) {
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

inline fn narrow16(comptime T: type, comptime U: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, U) {
    if (N < 8) {
        const padded = @shuffle(T, value, undefined, padMask(8, N));
        const p = if (T == i16)
            (if (U == i8) packsswb128(padded, padded) else packuswb128(padded, padded))
        else
            (if (U == i8) u16PairToI8x16(padded, padded) else packuswb128(u16ClampForPack8Sse2(padded), u16ClampForPack8Sse2(padded)));
        return @shuffle(U, p, undefined, iotaMask(N));
    }
    if (N == 8) {
        const p = if (T == i16)
            (if (U == i8) packsswb128(value, value) else packuswb128(value, value))
        else
            (if (U == i8) u16PairToI8x16(value, value) else packuswb128(u16ClampForPack8Sse2(value), u16ClampForPack8Sse2(value)));
        return @shuffle(U, p, undefined, iotaMask(8));
    }
    if (comptime has_avx2 and N >= 32) {
        const pairs: [N / 32][2]@Vector(16, T) = @bitCast(value);
        var out: [N / 32]@Vector(32, U) = undefined;
        inline for (0..N / 32) |i| {
            out[i] = if (T == i16)
                (if (U == i8) permQ0213(I8x32, packsswb256(pairs[i][0], pairs[i][1])) else permQ0213(U8x32, packuswb256(pairs[i][0], pairs[i][1])))
            else
                (if (U == i8) u16PairToI8x32Avx2(pairs[i][0], pairs[i][1]) else permQ0213(U8x32, packuswb256(u16ClampForPack16Avx2(pairs[i][0]), u16ClampForPack16Avx2(pairs[i][1]))));
        }
        return @bitCast(out);
    }
    const pairs: [N / 16][2]@Vector(8, T) = @bitCast(value);
    var out: [N / 16]@Vector(16, U) = undefined;
    inline for (0..N / 16) |i| {
        out[i] = if (T == i16)
            (if (U == i8) packsswb128(pairs[i][0], pairs[i][1]) else packuswb128(pairs[i][0], pairs[i][1]))
        else
            (if (U == i8) u16PairToI8x16(pairs[i][0], pairs[i][1]) else packuswb128(u16ClampForPack8Sse2(pairs[i][0]), u16ClampForPack8Sse2(pairs[i][1])));
    }
    return @bitCast(out);
}

inline fn narrow32(comptime T: type, comptime U: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, U) {
    if (N == 2) {
        const padded = @shuffle(T, value, undefined, [4]i32{ 0, 1, 0, 1 });
        if (T == i32) return packI32Pair(U, 2, padded, padded);
        if (comptime has_sse41 and U == i16) return @shuffle(i16, u32PairToI16x8Sse41(padded, padded), undefined, [2]i32{ 0, 1 });
        const c = u32ClampForPack4Sse2(padded);
        return packU32ClampedPair(U, 2, c, c);
    }
    if (N == 4) {
        if (T == i32) return packI32Pair(U, 4, value, value);
        if (comptime has_sse41 and U == i16) return @shuffle(i16, u32PairToI16x8Sse41(value, value), undefined, [4]i32{ 0, 1, 2, 3 });
        const c = u32ClampForPack4Sse2(value);
        return packU32ClampedPair(U, 4, c, c);
    }
    if (comptime (U == u8 or U == i8) and has_avx2 and N >= 32) {
        const quads: [N / 32][4]@Vector(8, T) = @bitCast(value);
        var out: [N / 32]@Vector(32, U) = undefined;
        inline for (0..N / 32) |i| {
            const r0 = packssdw256(@bitCast(quads[i][0]), @bitCast(quads[i][1]));
            const r1 = packssdw256(@bitCast(quads[i][2]), @bitCast(quads[i][3]));
            if (T == i32) {
                out[i] = if (U == i8) permDword4x(I8x32, packsswb256(r0, r1)) else permDword4x(U8x32, packuswb256(r0, r1));
            } else if (U == i8) {
                const raw_u8: U8x32 = @bitCast(packsswb256(r0, r1));
                out[i] = permDword4x(I8x32, @intCast(@min(raw_u8, @as(U8x32, @splat(0x7f)))));
            } else {
                const w0 = u16ClampForPack16Avx2(@bitCast(r0));
                const w1 = u16ClampForPack16Avx2(@bitCast(r1));
                out[i] = permDword4x(U8x32, packuswb256(w0, w1));
            }
        }
        return @bitCast(out);
    }
    if (comptime (U == u8 or U == i8) and N >= 16) {
        const quads: [N / 16][4]@Vector(4, T) = @bitCast(value);
        var out: [N / 16]@Vector(16, U) = undefined;
        inline for (0..N / 16) |i| {
            const c0 = if (T == i32) quads[i][0] else u32ClampForPack4Sse2(quads[i][0]);
            const c1 = if (T == i32) quads[i][1] else u32ClampForPack4Sse2(quads[i][1]);
            const c2 = if (T == i32) quads[i][2] else u32ClampForPack4Sse2(quads[i][2]);
            const c3 = if (T == i32) quads[i][3] else u32ClampForPack4Sse2(quads[i][3]);
            const w0 = packssdw128(c0, c1);
            const w1 = packssdw128(c2, c3);
            out[i] = if (U == i8) packsswb128(w0, w1) else packuswb128(w0, w1);
        }
        return @bitCast(out);
    }
    if (comptime (U == u16 or U == i16) and has_avx2 and N >= 16) {
        const pairs: [N / 16][2]@Vector(8, T) = @bitCast(value);
        var out: [N / 16]@Vector(16, U) = undefined;
        inline for (0..N / 16) |i| {
            if (T == i32) {
                out[i] = if (U == i16) permQ0213(I16x16, packssdw256(pairs[i][0], pairs[i][1])) else permQ0213(U16x16, packusdw256(pairs[i][0], pairs[i][1]));
            } else {
                out[i] = if (U == i16) u32PairToI16x16Avx2(pairs[i][0], pairs[i][1]) else permQ0213(U16x16, packusdw256(u32ClampForPack8Avx2(pairs[i][0]), u32ClampForPack8Avx2(pairs[i][1])));
            }
        }
        return @bitCast(out);
    }
    const pairs: [N / 8][2]@Vector(4, T) = @bitCast(value);
    var out: [N / 8]@Vector(8, U) = undefined;
    inline for (0..N / 8) |i| {
        if (T == i32) {
            out[i] = packI32Pair(U, 8, pairs[i][0], pairs[i][1]);
        } else if (comptime has_sse41 and U == i16) {
            out[i] = u32PairToI16x8Sse41(pairs[i][0], pairs[i][1]);
        } else {
            out[i] = packU32ClampedPair(U, 8, u32ClampForPack4Sse2(pairs[i][0]), u32ClampForPack4Sse2(pairs[i][1]));
        }
    }
    return @bitCast(out);
}

pub fn supportsNarrowSat(comptime T: type, comptime U: type, comptime N: usize) bool {
    _ = U;
    if (!has_sse2 or N < 2) return false;
    return T == u64 or T == i64 or T == u32 or T == i32 or T == u16 or T == i16;
}

pub inline fn narrowSat(comptime T: type, comptime U: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, U) {
    if (T == u64 or T == i64) return ns64.narrowSat64(T, U, N, value);
    if (T == u16 or T == i16) return narrow16(T, U, N, value);
    return narrow32(T, U, N, value);
}
