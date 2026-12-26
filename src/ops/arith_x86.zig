const std = @import("std");
const builtin = @import("builtin");

pub const has_sse2 = builtin.zig_backend == .stage2_llvm and builtin.cpu.arch == .x86_64 and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse) and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
pub const has_sse41 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_1);
pub const has_sse42 = has_sse41 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2);
pub const has_avx = has_sse42 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx);
pub const has_avx2 = has_avx and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);
const has_avx512vl = has_avx2 and
    std.Target.x86.featureSetHas(builtin.cpu.features, .avx512f) and
    std.Target.x86.featureSetHas(builtin.cpu.features, .avx512vl);

pub fn supportsSaturatingAdd(comptime T: type, comptime N: usize) bool {
    if (!has_sse2 or has_avx512vl or N * @sizeOf(T) < 16) return false;
    return switch (T) {
        i64 => true,
        u64 => !has_sse42,
        i32 => !has_sse41,
        else => false,
    };
}

pub fn supportsSaturatingSub(comptime T: type, comptime N: usize) bool {
    if (!has_sse2 or has_avx512vl or N * @sizeOf(T) < 16) return false;
    return switch (T) {
        i64 => true,
        u64 => !has_sse42,
        i32 => has_sse41,
        else => false,
    };
}

pub fn supportsWideningMul(comptime T: type, comptime U: type, comptime N: usize) bool {
    if (!has_sse2 or has_avx512vl or N * @sizeOf(T) < 16) return false;
    if (@typeInfo(T) != .int or @typeInfo(U) != .int) return false;
    if (@typeInfo(T).int.signedness != @typeInfo(U).int.signedness) return false;
    if (@bitSizeOf(U) < @bitSizeOf(T) * 2) return false;
    return switch (T) {
        i32 => !has_sse41,
        i16, u16 => has_sse41,
        i8 => !has_sse41,
        else => false,
    };
}

pub fn supportsMulHigh(comptime T: type, comptime N: usize) bool {
    return has_sse2 and !has_sse41 and T == i32 and N >= 4;
}

pub fn supportsAverageI64(comptime T: type, comptime N: usize) bool {
    return has_sse2 and !has_sse41 and T == i64 and N >= 2;
}

// --- Direct LLVM x86 intrinsic wrappers ---

inline fn blendvPs128(a: @Vector(4, f32), b: @Vector(4, f32), m: @Vector(4, f32)) @Vector(4, f32) {
    return @extern(*const fn (@Vector(4, f32), @Vector(4, f32), @Vector(4, f32)) callconv(.c) @Vector(4, f32), .{ .name = "llvm.x86.sse41.blendvps" })(a, b, m);
}
inline fn blendvPs256(a: @Vector(8, f32), b: @Vector(8, f32), m: @Vector(8, f32)) @Vector(8, f32) {
    return @extern(*const fn (@Vector(8, f32), @Vector(8, f32), @Vector(8, f32)) callconv(.c) @Vector(8, f32), .{ .name = "llvm.x86.avx.blendv.ps.256" })(a, b, m);
}
inline fn blendvPd128(a: @Vector(2, f64), b: @Vector(2, f64), m: @Vector(2, f64)) @Vector(2, f64) {
    return @extern(*const fn (@Vector(2, f64), @Vector(2, f64), @Vector(2, f64)) callconv(.c) @Vector(2, f64), .{ .name = "llvm.x86.sse41.blendvpd" })(a, b, m);
}
inline fn blendvPd256(a: @Vector(4, f64), b: @Vector(4, f64), m: @Vector(4, f64)) @Vector(4, f64) {
    return @extern(*const fn (@Vector(4, f64), @Vector(4, f64), @Vector(4, f64)) callconv(.c) @Vector(4, f64), .{ .name = "llvm.x86.avx.blendv.pd.256" })(a, b, m);
}
inline fn pmuludq128(a: @Vector(4, u32), b: @Vector(4, u32)) @Vector(2, u64) {
    return @extern(*const fn (@Vector(4, u32), @Vector(4, u32)) callconv(.c) @Vector(2, u64), .{ .name = "llvm.x86.sse2.pmulu.dq" })(a, b);
}
inline fn pmulhw128(a: @Vector(8, i16), b: @Vector(8, i16)) @Vector(8, i16) {
    return @extern(*const fn (@Vector(8, i16), @Vector(8, i16)) callconv(.c) @Vector(8, i16), .{ .name = "llvm.x86.sse2.pmulh.w" })(a, b);
}
inline fn pmulhuw128(a: @Vector(8, u16), b: @Vector(8, u16)) @Vector(8, u16) {
    return @extern(*const fn (@Vector(8, u16), @Vector(8, u16)) callconv(.c) @Vector(8, u16), .{ .name = "llvm.x86.sse2.pmulhu.w" })(a, b);
}
inline fn pmulhw256(a: @Vector(16, i16), b: @Vector(16, i16)) @Vector(16, i16) {
    return @extern(*const fn (@Vector(16, i16), @Vector(16, i16)) callconv(.c) @Vector(16, i16), .{ .name = "llvm.x86.avx2.pmulh.w" })(a, b);
}
inline fn pmulhuw256(a: @Vector(16, u16), b: @Vector(16, u16)) @Vector(16, u16) {
    return @extern(*const fn (@Vector(16, u16), @Vector(16, u16)) callconv(.c) @Vector(16, u16), .{ .name = "llvm.x86.avx2.pmulhu.w" })(a, b);
}
inline fn psrlqi128(v: @Vector(2, i64), comptime c: i32) @Vector(2, i64) {
    return @extern(*const fn (@Vector(2, i64), i32) callconv(.c) @Vector(2, i64), .{ .name = "llvm.x86.sse2.psrli.q" })(v, c);
}
inline fn psllqi128(v: @Vector(2, i64), comptime c: i32) @Vector(2, i64) {
    return @extern(*const fn (@Vector(2, i64), i32) callconv(.c) @Vector(2, i64), .{ .name = "llvm.x86.sse2.pslli.q" })(v, c);
}
inline fn psradi128(v: @Vector(4, i32), comptime c: i32) @Vector(4, i32) {
    return @extern(*const fn (@Vector(4, i32), i32) callconv(.c) @Vector(4, i32), .{ .name = "llvm.x86.sse2.psrai.d" })(v, c);
}

inline fn blendSign(comptime T: type, comptime W: usize, no: @Vector(W, T), yes: @Vector(W, T), msb_mask: @Vector(W, T)) @Vector(W, T) {
    if (comptime T == i32 or T == u32) {
        if (comptime W == 8 and has_avx) return @bitCast(blendvPs256(@bitCast(no), @bitCast(yes), @bitCast(msb_mask)));
        return @bitCast(blendvPs128(@bitCast(no), @bitCast(yes), @bitCast(msb_mask)));
    }
    if (comptime W == 4 and has_avx) return @bitCast(blendvPd256(@bitCast(no), @bitCast(yes), @bitCast(msb_mask)));
    return @bitCast(blendvPd128(@bitCast(no), @bitCast(yes), @bitCast(msb_mask)));
}

/// Broadcast the MSB of each 64-bit lane to all 64 bits on SSE2 via PSHUFD+PSRAD.
inline fn broadcastMsb64Sse2(x: @Vector(2, u64)) @Vector(2, u64) {
    const d: @Vector(4, i32) = @bitCast(x);
    const dup = @shuffle(i32, d, undefined, [4]i32{ 1, 1, 3, 3 });
    return @bitCast(psradi128(dup, 31));
}

// ---------------------------------------------------------------------------
// Saturating Add / Sub (i64, u64, i32)
// ---------------------------------------------------------------------------

inline fn satAddChunk(comptime T: type, comptime W: usize, a: @Vector(W, T), b: @Vector(W, T)) @Vector(W, T) {
    if (comptime T == i64) {
        const U = @Vector(W, u64);
        const I = @Vector(W, i64);
        const au: U = @bitCast(a);
        const bu: U = @bitCast(b);
        const sum_u = au +% bu;
        const bound = @as(U, @splat(@as(u64, std.math.maxInt(i64)))) +% (au >> @as(@Vector(W, u6), @splat(63)));
        if (comptime has_sse42) {
            const sum_i: I = @bitCast(sum_u);
            const gt: U = @bitCast(@select(i64, a > sum_i, @as(I, @splat(-1)), @as(I, @splat(0))));
            return @bitCast(blendSign(u64, W, sum_u, bound, gt ^ bu));
        }
        const ovf = (~(au ^ bu)) & (au ^ sum_u);
        if (comptime has_sse41) return @bitCast(blendSign(u64, W, sum_u, bound, ovf));
        const mask = broadcastMsb64Sse2(ovf);
        return @bitCast((bound & mask) | (sum_u & ~mask));
    }
    if (comptime T == u64) {
        const sum = a +% b;
        const carry = (a & b) | ((a | b) & ~sum);
        return sum | broadcastMsb64Sse2(carry);
    }
    // i32 on SSE2 (!has_sse41)
    const I = @Vector(W, i32);
    const U = @Vector(W, u32);
    const sum = a +% b;
    const gt: I = @select(i32, a > sum, @as(I, @splat(-1)), @as(I, @splat(0)));
    const mask = gt ^ (b >> @as(@Vector(W, u5), @splat(31)));
    const bound: I = @bitCast(@as(U, @splat(@as(u32, std.math.maxInt(i32)))) +% (@as(U, @bitCast(a)) >> @as(@Vector(W, u5), @splat(31))));
    return (bound & mask) | (sum & ~mask);
}

inline fn satSubChunk(comptime T: type, comptime W: usize, a: @Vector(W, T), b: @Vector(W, T)) @Vector(W, T) {
    if (comptime T == i64) {
        const U = @Vector(W, u64);
        const I = @Vector(W, i64);
        const au: U = @bitCast(a);
        const bu: U = @bitCast(b);
        const diff_u = au -% bu;
        const bound = @as(U, @splat(@as(u64, std.math.maxInt(i64)))) +% (au >> @as(@Vector(W, u6), @splat(63)));
        if (comptime has_sse42) {
            const diff_i: I = @bitCast(diff_u);
            const gt: U = @bitCast(@select(i64, diff_i > a, @as(I, @splat(-1)), @as(I, @splat(0))));
            return @bitCast(blendSign(u64, W, diff_u, bound, gt ^ bu));
        }
        const ovf = (au ^ bu) & (au ^ diff_u);
        if (comptime has_sse41) return @bitCast(blendSign(u64, W, diff_u, bound, ovf));
        const mask = broadcastMsb64Sse2(ovf);
        return @bitCast((bound & mask) | (diff_u & ~mask));
    }
    if (comptime T == u64) {
        const diff = a -% b;
        const borrow = (~a & b) | (~(a ^ b) & diff);
        return diff & ~broadcastMsb64Sse2(borrow);
    }
    // i32 on SSE4.1+ / AVX2
    const I = @Vector(W, i32);
    const U = @Vector(W, u32);
    const diff = a -% b;
    const gt: I = @select(i32, diff > a, @as(I, @splat(-1)), @as(I, @splat(0)));
    const bound: I = @bitCast(@as(U, @splat(@as(u32, std.math.maxInt(i32)))) +% (@as(U, @bitCast(a)) >> @as(@Vector(W, u5), @splat(31))));
    return blendSign(i32, W, diff, bound, gt ^ b);
}

pub inline fn saturatingAdd(comptime T: type, comptime N: usize, a: @Vector(N, T), b: @Vector(N, T)) @Vector(N, T) {
    const bytes = N * @sizeOf(T);
    const chunk_bytes: usize = if (comptime has_avx2 and bytes >= 32) 32 else 16;
    const lanes = chunk_bytes / @sizeOf(T);
    if (comptime N == lanes) return satAddChunk(T, lanes, a, b);
    const Chunk = @Vector(lanes, T);
    const ca: [N / lanes]Chunk = @bitCast(a);
    const cb: [N / lanes]Chunk = @bitCast(b);
    var out: [N / lanes]Chunk = undefined;
    inline for (0..N / lanes) |i| out[i] = satAddChunk(T, lanes, ca[i], cb[i]);
    return @bitCast(out);
}

pub inline fn saturatingSub(comptime T: type, comptime N: usize, a: @Vector(N, T), b: @Vector(N, T)) @Vector(N, T) {
    const bytes = N * @sizeOf(T);
    const chunk_bytes: usize = if (comptime has_avx2 and bytes >= 32) 32 else 16;
    const lanes = chunk_bytes / @sizeOf(T);
    if (comptime N == lanes) return satSubChunk(T, lanes, a, b);
    const Chunk = @Vector(lanes, T);
    const ca: [N / lanes]Chunk = @bitCast(a);
    const cb: [N / lanes]Chunk = @bitCast(b);
    var out: [N / lanes]Chunk = undefined;
    inline for (0..N / lanes) |i| out[i] = satSubChunk(T, lanes, ca[i], cb[i]);
    return @bitCast(out);
}

// ---------------------------------------------------------------------------
// Widening Multiply (i32->i64 SSE2, u16/i16->u32/i32 SSE2/v2/v3, i8->i16 SSE2)
// ---------------------------------------------------------------------------

/// Exact signed 32x32->64 on SSE2 via PMULUDQ minus high-half sign correction:
/// a*b = au*bu - (((sign(a) & b) + (sign(b) & a)) << 32) (mod 2^64).
inline fn wideningMulI32ChunkSse2(a: @Vector(4, i32), b: @Vector(4, i32)) @Vector(4, i64) {
    const sa = psradi128(a, 31);
    const sb = psradi128(b, 31);
    const corr: @Vector(2, u64) = @bitCast((sa & b) +% (sb & a));
    const au: @Vector(4, u32) = @bitCast(a);
    const bu: @Vector(4, u32) = @bitCast(b);
    const a_odd = @shuffle(u32, au, undefined, [4]i32{ 1, 1, 3, 3 });
    const b_odd = @shuffle(u32, bu, undefined, [4]i32{ 1, 1, 3, 3 });
    const p_even = pmuludq128(au, bu) -% @as(@Vector(2, u64), @bitCast(psllqi128(@bitCast(corr), 32)));
    const p_odd = pmuludq128(a_odd, b_odd) -% (corr & @as(@Vector(2, u64), @splat(0xFFFF_FFFF_0000_0000)));
    const lo: @Vector(2, i64) = @bitCast(@shuffle(u64, p_even, p_odd, [2]i32{ 0, ~@as(i32, 0) }));
    const hi: @Vector(2, i64) = @bitCast(@shuffle(u64, p_even, p_odd, [2]i32{ 1, ~@as(i32, 1) }));
    return @bitCast([2]@Vector(2, i64){ lo, hi });
}

/// 16x16->32 via PMULLW + PMULHW/PMULHUW + in-lane unpack (avoids 2-uop PMULLD).
inline fn wideningMul16Chunk(comptime T: type, comptime W: usize, a: @Vector(W, T), b: @Vector(W, T)) @Vector(W, @Int(@typeInfo(T).int.signedness, 32)) {
    const D = @Int(@typeInfo(T).int.signedness, 32);
    const lo16 = a *% b;
    const hi16 = if (comptime W == 16 and has_avx2)
        (if (T == i16) pmulhw256(a, b) else pmulhuw256(a, b))
    else
        (if (T == i16) pmulhw128(a, b) else pmulhuw128(a, b));
    if (comptime W == 16) {
        // Explicit in-lane unpack lowers to vpunpcklwd/hwd + vinserti128 + vperm2i128.
        const u_lo: [2]@Vector(4, D) = @bitCast(@shuffle(T, lo16, hi16, [16]i32{ 0, -1, 1, -2, 2, -3, 3, -4, 8, -9, 9, -10, 10, -11, 11, -12 }));
        const u_hi: [2]@Vector(4, D) = @bitCast(@shuffle(T, lo16, hi16, [16]i32{ 4, -5, 5, -6, 6, -7, 7, -8, 12, -13, 13, -14, 14, -15, 15, -16 }));
        return @bitCast([4]@Vector(4, D){ u_lo[0], u_hi[0], u_lo[1], u_hi[1] });
    }
    const out_lo: @Vector(4, D) = @bitCast(@shuffle(T, lo16, hi16, [8]i32{ 0, -1, 1, -2, 2, -3, 3, -4 }));
    const out_hi: @Vector(4, D) = @bitCast(@shuffle(T, lo16, hi16, [8]i32{ 4, -5, 5, -6, 6, -7, 7, -8 }));
    return @bitCast([2]@Vector(4, D){ out_lo, out_hi });
}

/// Exact signed 8x8->16 on SSE2 via PMULHW((a<<8), (b<<8)) and PMULHW(a&0xFF00, b&0xFF00):
/// ((x*256)*(y*256)) >> 16 == x*y for all x, y in [-128, 127].
inline fn wideningMulI8ChunkSse2(a: @Vector(16, i8), b: @Vector(16, i8)) @Vector(16, i16) {
    const WV = @Vector(8, i16);
    const aw: WV = @bitCast(a);
    const bw: WV = @bitCast(b);
    const sh8: @Vector(8, u4) = @splat(8);
    const hi_mask: WV = @splat(@bitCast(@as(u16, 0xFF00)));
    const pe = pmulhw128(aw << sh8, bw << sh8);
    const po = pmulhw128(aw & hi_mask, bw & hi_mask);
    const lo = @shuffle(i16, pe, po, [8]i32{ 0, -1, 1, -2, 2, -3, 3, -4 });
    const hi = @shuffle(i16, pe, po, [8]i32{ 4, -5, 5, -6, 6, -7, 7, -8 });
    return @bitCast([2]WV{ lo, hi });
}

inline fn wideningMulChunk(comptime T: type, comptime W: usize, a: @Vector(W, T), b: @Vector(W, T)) @Vector(W, @Int(@typeInfo(T).int.signedness, 2 * @bitSizeOf(T))) {
    return switch (T) {
        i32 => wideningMulI32ChunkSse2(a, b),
        i16, u16 => wideningMul16Chunk(T, W, a, b),
        i8 => wideningMulI8ChunkSse2(a, b),
        else => unreachable,
    };
}

pub inline fn wideningMul(comptime T: type, comptime U: type, comptime N: usize, a: @Vector(N, T), b: @Vector(N, T)) @Vector(N, U) {
    const Double = @Int(@typeInfo(T).int.signedness, 2 * @bitSizeOf(T));
    const bytes = N * @sizeOf(T);
    const chunk_bytes: usize = if (comptime has_avx2 and bytes >= 32 and (T == u16 or T == i16)) 32 else 16;
    const lanes = chunk_bytes / @sizeOf(T);
    const double_res: @Vector(N, Double) = if (comptime N == lanes)
        wideningMulChunk(T, lanes, a, b)
    else blk: {
        const InChunk = @Vector(lanes, T);
        const OutChunk = @Vector(lanes, Double);
        const ca: [N / lanes]InChunk = @bitCast(a);
        const cb: [N / lanes]InChunk = @bitCast(b);
        var out: [N / lanes]OutChunk = undefined;
        inline for (0..N / lanes) |i| out[i] = wideningMulChunk(T, lanes, ca[i], cb[i]);
        break :blk @bitCast(out);
    };
    if (comptime U == Double) return double_res;
    return @intCast(double_res);
}

// ---------------------------------------------------------------------------
// High Multiply (i32 on SSE2) and Signed 64-bit Averages (SSE2)
// ---------------------------------------------------------------------------

inline fn mulHighI32ChunkSse2(a: @Vector(4, i32), b: @Vector(4, i32)) @Vector(4, i32) {
    const sa = psradi128(a, 31);
    const sb = psradi128(b, 31);
    const corr = (sa & b) +% (sb & a);
    const au: @Vector(4, u32) = @bitCast(a);
    const bu: @Vector(4, u32) = @bitCast(b);
    const a_odd = @shuffle(u32, au, undefined, [4]i32{ 1, 1, 3, 3 });
    const b_odd = @shuffle(u32, bu, undefined, [4]i32{ 1, 1, 3, 3 });
    const pe: @Vector(4, f32) = @bitCast(pmuludq128(au, bu));
    const po: @Vector(4, f32) = @bitCast(pmuludq128(a_odd, b_odd));
    const merged: @Vector(4, u32) = @bitCast(@shuffle(f32, pe, po, [4]i32{ 1, 3, ~@as(i32, 1), ~@as(i32, 3) }));
    const uhi: @Vector(4, i32) = @bitCast(@shuffle(u32, merged, undefined, [4]i32{ 0, 2, 1, 3 }));
    return uhi -% corr;
}

pub inline fn mulHigh(comptime T: type, comptime N: usize, a: @Vector(N, T), b: @Vector(N, T)) @Vector(N, T) {
    if (comptime N == 4) return mulHighI32ChunkSse2(a, b);
    const Chunk = @Vector(4, i32);
    const ca: [N / 4]Chunk = @bitCast(a);
    const cb: [N / 4]Chunk = @bitCast(b);
    var out: [N / 4]Chunk = undefined;
    inline for (0..N / 4) |i| out[i] = mulHighI32ChunkSse2(ca[i], cb[i]);
    return @bitCast(out);
}

/// Exact i64 arithmetic shift right by 1 without shuffles:
/// (x >>_u 1) | (x & minInt(i64)).
inline fn ashr1I64Chunk(x: @Vector(2, i64)) @Vector(2, i64) {
    const sign_mask: @Vector(2, i64) = @splat(std.math.minInt(i64));
    return psrlqi128(x, 1) | (x & sign_mask);
}

pub inline fn averageFloorI64(comptime N: usize, a: @Vector(N, i64), b: @Vector(N, i64)) @Vector(N, i64) {
    if (comptime N == 2) return (a & b) +% ashr1I64Chunk(a ^ b);
    const Chunk = @Vector(2, i64);
    const ca: [N / 2]Chunk = @bitCast(a);
    const cb: [N / 2]Chunk = @bitCast(b);
    var out: [N / 2]Chunk = undefined;
    inline for (0..N / 2) |i| out[i] = (ca[i] & cb[i]) +% ashr1I64Chunk(ca[i] ^ cb[i]);
    return @bitCast(out);
}

pub inline fn averageCeilI64(comptime N: usize, a: @Vector(N, i64), b: @Vector(N, i64)) @Vector(N, i64) {
    if (comptime N == 2) return (a | b) -% ashr1I64Chunk(a ^ b);
    const Chunk = @Vector(2, i64);
    const ca: [N / 2]Chunk = @bitCast(a);
    const cb: [N / 2]Chunk = @bitCast(b);
    var out: [N / 2]Chunk = undefined;
    inline for (0..N / 2) |i| out[i] = (ca[i] | cb[i]) -% ashr1I64Chunk(ca[i] ^ cb[i]);
    return @bitCast(out);
}
