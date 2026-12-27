//! Public x86-64 SSE2/SSSE3/SSE4.1/AVX2 bit, widening, byte-multiply, and
//! saturating-magnitude vector primitives.
const std = @import("std");
const builtin = @import("builtin");
const shift = @import("bits_shift_x86.zig");

pub const has_sse2 = shift.has_sse2;
pub const has_ssse3 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3);
pub const has_avx2 = shift.has_avx2;

pub const supportsShift = shift.supportsShift;
pub const shiftLeft = shift.shiftLeft;
pub const shiftRight = shift.shiftRight;
pub const rotateLeft = shift.rotateLeft;
pub const rotateRight = shift.rotateRight;

pub fn supportsPairwise(comptime T: type, comptime N: usize) bool {
    return has_sse2 and @bitSizeOf(T) <= 32 and N >= 2 and N * @sizeOf(T) >= 16;
}

pub fn supportsMulHighBytes(comptime T: type, comptime N: usize) bool {
    return has_sse2 and (T == u8 or T == i8) and N * @sizeOf(T) >= 16;
}

pub const has_sse41 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_1);

pub fn supportsClz(comptime T: type, comptime N: usize) bool {
    return has_sse2 and (@bitSizeOf(T) == 32 or @bitSizeOf(T) == 64) and N * @sizeOf(T) >= 16;
}

pub fn supportsCtz(comptime T: type, comptime N: usize) bool {
    return has_sse2 and @bitSizeOf(T) == 32 and N >= 4;
}

pub const has_vpopcnt = has_sse2 and
    (std.Target.x86.featureSetHas(builtin.cpu.features, .avx512vpopcntdq) or
        std.Target.x86.featureSetHas(builtin.cpu.features, .avx512bitalg));

pub fn supportsPopCount(comptime T: type, comptime N: usize) bool {
    const bytes = N * @sizeOf(T);
    if (!has_sse2 or has_vpopcnt or bytes < 16) return false;
    return (@bitSizeOf(T) == 16 and has_ssse3) or @bitSizeOf(T) == 32;
}

pub fn supportsByteSwap(comptime T: type, comptime N: usize) bool {
    return has_sse2 and !has_ssse3 and @bitSizeOf(T) >= 32 and N >= 2 and N * @sizeOf(T) >= 8;
}

pub fn supportsSaturatingAbs(comptime T: type) bool {
    return has_sse2 and @typeInfo(T).int.signedness == .signed;
}

inline fn pairwiseDoubleChunk(comptime T: type, comptime chunk_bytes: usize, chunk: @Vector(chunk_bytes / @sizeOf(T), T)) @Vector(chunk_bytes / (2 * @sizeOf(T)), @Int(@typeInfo(T).int.signedness, 2 * @bitSizeOf(T))) {
    const Double = @Int(@typeInfo(T).int.signedness, 2 * @bitSizeOf(T));
    const half_lanes = chunk_bytes / (2 * @sizeOf(T));
    const Out = @Vector(half_lanes, Double);
    if (comptime T == i16) {
        const In = @Vector(chunk_bytes / 2, i16);
        const ones: In = @splat(1);
        const name = if (chunk_bytes == 32) "llvm.x86.avx2.pmadd.wd" else "llvm.x86.sse2.pmadd.wd";
        return @extern(*const fn (In, In) callconv(.c) Out, .{ .name = name })(chunk, ones);
    }
    if (comptime T == u8) {
        if (comptime chunk_bytes == 32 or has_ssse3) {
            const UIn = @Vector(chunk_bytes, u8);
            const SIn = @Vector(chunk_bytes, i8);
            const SOut = @Vector(half_lanes, i16);
            const ones: SIn = @splat(1);
            const name = if (chunk_bytes == 32) "llvm.x86.avx2.pmadd.ub.sw" else "llvm.x86.ssse3.pmadd.ub.sw.128";
            return @bitCast(@extern(*const fn (UIn, SIn) callconv(.c) SOut, .{ .name = name })(chunk, ones));
        }
        const words: Out = @bitCast(chunk);
        return (words & @as(Out, @splat(0x00FF))) +% (words >> @as(@Vector(half_lanes, u4), @splat(8)));
    }
    if (comptime T == i8) {
        if (comptime chunk_bytes == 32 or has_ssse3) {
            const UIn = @Vector(chunk_bytes, u8);
            const SIn = @Vector(chunk_bytes, i8);
            const ones: UIn = @splat(1);
            const name = if (chunk_bytes == 32) "llvm.x86.avx2.pmadd.ub.sw" else "llvm.x86.ssse3.pmadd.ub.sw.128";
            return @extern(*const fn (UIn, SIn) callconv(.c) Out, .{ .name = name })(ones, chunk);
        }
        const UWords = @Vector(half_lanes, u16);
        const words: UWords = @bitCast(chunk);
        const biased = words ^ @as(UWords, @splat(0x8080));
        return @bitCast((biased | @as(UWords, @splat(0xFF00))) +% (biased >> @as(@Vector(half_lanes, u4), @splat(8))));
    }
    if (comptime T == u16) {
        const dwords: Out = @bitCast(chunk);
        return (dwords & @as(Out, @splat(0x0000_FFFF))) +% (dwords >> @as(@Vector(half_lanes, u5), @splat(16)));
    }
    if (comptime T == u32) {
        const qwords: Out = @bitCast(chunk);
        return (qwords & @as(Out, @splat(0x0000_0000_FFFF_FFFF))) +% (qwords >> @as(@Vector(half_lanes, u6), @splat(32)));
    }
    if (comptime T == i32) {
        const UQ = @Vector(half_lanes, u64);
        const qwords: UQ = @bitCast(chunk);
        const biased = qwords ^ @as(UQ, @splat(0x8000_0000_8000_0000));
        const lo_neg = biased | @as(UQ, @splat(0xFFFF_FFFF_0000_0000));
        return @bitCast(lo_neg +% (biased >> @as(@Vector(half_lanes, u6), @splat(32))));
    }
    unreachable;
}

pub inline fn pairwiseWideningAdd(comptime T: type, comptime U: type, comptime N: usize, value: @Vector(N, T)) @Vector(N / 2, U) {
    const Double = @Int(@typeInfo(T).int.signedness, 2 * @bitSizeOf(T));
    const bytes = N * @sizeOf(T);
    const chunk_bytes: usize = if (comptime has_avx2 and bytes >= 32) 32 else 16;
    const lanes = chunk_bytes / @sizeOf(T);
    const double_result: @Vector(N / 2, Double) = if (comptime N == lanes)
        pairwiseDoubleChunk(T, chunk_bytes, value)
    else blk: {
        const InChunk = @Vector(lanes, T);
        const OutChunk = @Vector(lanes / 2, Double);
        const chunks: [N / lanes]InChunk = @bitCast(value);
        var out: [N / lanes]OutChunk = undefined;
        inline for (0..N / lanes) |i| out[i] = pairwiseDoubleChunk(T, chunk_bytes, chunks[i]);
        break :blk @bitCast(out);
    };
    if (comptime U == Double) return double_result;
    return @intCast(double_result);
}

inline fn pmulhWChunk(comptime chunk_bytes: usize, a: @Vector(chunk_bytes / 2, i16), b: @Vector(chunk_bytes / 2, i16)) @Vector(chunk_bytes / 2, i16) {
    const W = @Vector(chunk_bytes / 2, i16);
    const name = if (chunk_bytes == 32) "llvm.x86.avx2.pmulh.w" else "llvm.x86.sse2.pmulh.w";
    return @extern(*const fn (W, W) callconv(.c) W, .{ .name = name })(a, b);
}

inline fn mulHighBytesChunk(comptime T: type, comptime chunk_bytes: usize, a: @Vector(chunk_bytes, T), b: @Vector(chunk_bytes, T)) @Vector(chunk_bytes, T) {
    const words = chunk_bytes / 2;
    const sh8: @Vector(words, u4) = @splat(8);
    if (comptime T == u8) {
        const WU = @Vector(words, u16);
        const aw: WU = @bitCast(a);
        const bw: WU = @bitCast(b);
        const lo_mask: WU = @splat(0x00FF);
        const pe = (aw & lo_mask) *% (bw & lo_mask);
        const name = if (chunk_bytes == 32) "llvm.x86.avx2.pmulhu.w" else "llvm.x86.sse2.pmulhu.w";
        const po = @extern(*const fn (WU, WU) callconv(.c) WU, .{ .name = name })(aw & ~lo_mask, bw & ~lo_mask);
        return @bitCast((pe >> sh8) | (po & ~lo_mask));
    }
    const WI = @Vector(words, i16);
    const WU = @Vector(words, u16);
    const aw: WI = @bitCast(a);
    const bw: WI = @bitCast(b);
    const hi_mask: WI = @splat(@bitCast(@as(u16, 0xFF00)));
    const pe: WU = @bitCast(pmulhWChunk(chunk_bytes, aw << sh8, bw << sh8));
    const po: WU = @bitCast(pmulhWChunk(chunk_bytes, aw & hi_mask, bw & hi_mask));
    return @bitCast((pe >> sh8) | (po & @as(WU, @splat(0xFF00))));
}

pub inline fn mulHighBytes(comptime T: type, comptime N: usize, a: @Vector(N, T), b: @Vector(N, T)) @Vector(N, T) {
    const chunk_bytes: usize = if (comptime has_avx2 and N >= 32) 32 else 16;
    if (comptime N == chunk_bytes) return mulHighBytesChunk(T, chunk_bytes, a, b);
    const Chunk = @Vector(chunk_bytes, T);
    const ca: [N / chunk_bytes]Chunk = @bitCast(a);
    const cb: [N / chunk_bytes]Chunk = @bitCast(b);
    var out: [N / chunk_bytes]Chunk = undefined;
    inline for (0..N / chunk_bytes) |i| out[i] = mulHighBytesChunk(T, chunk_bytes, ca[i], cb[i]);
    return @bitCast(out);
}

// ---------------------------------------------------------------------------
// Vector clz / ctz via IEEE-754 f32 exponent extraction (SSE2 / AVX2)
// ---------------------------------------------------------------------------

inline fn clz32Chunk(comptime W: usize, u: @Vector(W, u32)) @Vector(W, u32) {
    @setFloatMode(.strict);
    // Zero bit (msb - 24) when u >= 2^24 so signed i32->f32 never rounds up
    // into the next power of two. Negative i32 (u >= 2^31) yields biased
    // exponent | sign_bit in [391, 414], which saturates 158 -| e to 0.
    const norm: @Vector(W, i32) = @bitCast(u & ~(u >> @splat(24)));
    const f: @Vector(W, f32) = @floatFromInt(norm);
    const e: @Vector(W, u32) = @as(@Vector(W, u32), @bitCast(f)) >> @splat(23);
    const W16 = @Vector(W * 2, u16);
    const I16 = @Vector(W * 2, i16);
    const k158: W16 = @bitCast(@as(@Vector(W, u32), @splat(158)));
    const diff: I16 = @bitCast(k158 -| @as(W16, @bitCast(e)));
    const k32: I16 = @bitCast(@as(@Vector(W, u32), @splat(32)));
    const clamped: I16 = @min(diff, k32);
    return @bitCast(clamped);
}

inline fn clz64Chunk(comptime W: usize, u: @Vector(W, u64)) @Vector(W, u64) {
    const U32W = @Vector(W * 2, u32);
    const U64W = @Vector(W, u64);
    const u32s: U32W = @bitCast(u);
    const lz32: U64W = @bitCast(clz32Chunk(W * 2, u32s));
    const zero32: U32W = @splat(0);
    const eq0_mask: @Vector(W * 2, i32) = @select(i32, u32s == zero32, @as(@Vector(W * 2, i32), @splat(-1)), @as(@Vector(W * 2, i32), @splat(0)));
    // Odd dwords hold (hi == 0); shifting right by 32 puts 0x00000000_ffffffff
    // in each lane where hi == 0 and 0 where hi != 0.
    const hi_zero_lo32: U64W = @as(U64W, @bitCast(eq0_mask)) >> @splat(32);
    const clz_hi = lz32 >> @splat(32);
    return clz_hi +% (lz32 & hi_zero_lo32);
}

inline fn ctz32Chunk(comptime W: usize, u: @Vector(W, u32)) @Vector(W, u32) {
    @setFloatMode(.strict);
    // lsb has at most one set bit, so i32->f32 is always exact.
    const lsb: @Vector(W, i32) = @bitCast(u & (@as(@Vector(W, u32), @splat(0)) -% u));
    const f: @Vector(W, f32) = @floatFromInt(lsb);
    const e: @Vector(W, u32) = @as(@Vector(W, u32), @bitCast(f)) >> @splat(23);
    const I16 = @Vector(W * 2, i16);
    const k158: I16 = @bitCast(@as(@Vector(W, u32), @splat(158)));
    const e_min: I16 = @min(@as(I16, @bitCast(e)), k158);
    const e_clamped: @Vector(W, u32) = @bitCast(e_min);
    const diff = e_clamped -% @as(@Vector(W, u32), @splat(127));
    if (comptime has_sse41) {
        const clamped: @Vector(W, u32) = @min(diff, @as(@Vector(W, u32), @splat(32)));
        return clamped;
    }
    const U8 = @Vector(W * 4, u8);
    const k32: U8 = @bitCast(@as(@Vector(W, u32), @splat(32)));
    const clamped: U8 = @min(@as(U8, @bitCast(diff)), k32);
    return @bitCast(clamped);
}

pub inline fn clz(comptime T: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, T) {
    const U = @Int(.unsigned, @bitSizeOf(T));
    const bytes = N * @sizeOf(T);
    const chunk_bytes: usize = if (comptime has_avx2 and bytes >= 32) 32 else 16;
    const lanes = chunk_bytes / @sizeOf(T);
    const uval: @Vector(N, U) = @bitCast(value);
    if (comptime N == lanes) {
        return @bitCast(if (@bitSizeOf(T) == 32) clz32Chunk(lanes, uval) else clz64Chunk(lanes, uval));
    }
    const Chunk = @Vector(lanes, U);
    const chunks: [N / lanes]Chunk = @bitCast(uval);
    var out: [N / lanes]Chunk = undefined;
    inline for (0..N / lanes) |i| {
        out[i] = if (@bitSizeOf(T) == 32) clz32Chunk(lanes, chunks[i]) else clz64Chunk(lanes, chunks[i]);
    }
    return @bitCast(out);
}

pub inline fn ctz(comptime T: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, T) {
    const lanes: usize = if (comptime has_avx2 and N >= 8) 8 else 4;
    const uval: @Vector(N, u32) = @bitCast(value);
    if (comptime N == lanes) return @bitCast(ctz32Chunk(lanes, uval));
    const Chunk = @Vector(lanes, u32);
    const chunks: [N / lanes]Chunk = @bitCast(uval);
    var out: [N / lanes]Chunk = undefined;
    inline for (0..N / lanes) |i| out[i] = ctz32Chunk(lanes, chunks[i]);
    return @bitCast(out);
}

pub inline fn popCount(comptime T: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, T) {
    const bytes = N * @sizeOf(T);
    if (comptime @bitSizeOf(T) == 16) {
        const byte_pops: @Vector(bytes, u8) = @intCast(@popCount(@as(@Vector(bytes, u8), @bitCast(value))));
        return @bitCast(pairwiseWideningAdd(u8, u16, bytes, byte_pops));
    }
    if (comptime @bitSizeOf(T) == 32) {
        const word_pops: @Vector(bytes / 2, i16) = if (comptime has_ssse3) blk: {
            const byte_pops: @Vector(bytes, u8) = @intCast(@popCount(@as(@Vector(bytes, u8), @bitCast(value))));
            break :blk @bitCast(pairwiseWideningAdd(u8, u16, bytes, byte_pops));
        } else @intCast(@popCount(@as(@Vector(bytes / 2, u16), @bitCast(value))));
        return @bitCast(pairwiseWideningAdd(i16, i32, bytes / 2, word_pops));
    }
    unreachable;
}

pub inline fn byteSwap(comptime T: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, T) {
    const words_len = N * (@sizeOf(T) / 2);
    const W = @Vector(words_len, u16);
    const w: W = @bitCast(value);
    const bswapped: W = (w << @splat(8)) | (w >> @splat(8));
    const mask: @Vector(words_len, i32) = comptime blk: {
        const group = @sizeOf(T) / 2;
        var m: [words_len]i32 = undefined;
        for (0..words_len) |i| {
            const base = (i / group) * group;
            m[i] = @intCast(base + (group - 1 - (i % group)));
        }
        break :blk m;
    };
    return @bitCast(@shuffle(u16, bswapped, undefined, mask));
}

pub inline fn bitReverse(comptime T: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, T) {
    const Bytes = @Vector(N * @sizeOf(T), u8);
    return byteSwap(T, N, @bitCast(@bitReverse(@as(Bytes, @bitCast(value)))));
}

pub inline fn saturatingAbs(comptime T: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, T) {
    const V = @Vector(N, T);
    const U = @Int(.unsigned, @bitSizeOf(T));
    const UV = @Vector(N, U);
    return switch (T) {
        i8 => blk: {
            const neg = @as(V, @splat(0)) -| value;
            break :blk @bitCast(@min(@as(UV, @bitCast(value)), @as(UV, @bitCast(neg))));
        },
        i16 => @max(value, @as(V, @splat(0)) -| value),
        i32 => if (comptime has_sse41)
            @intCast(@min(@abs(value), @as(UV, @splat(0x7fff_ffff))))
        else blk: {
            const u = @abs(value);
            break :blk @bitCast(u -% (u >> @splat(31)));
        },
        i64 => blk: {
            const u = @abs(value);
            break :blk @bitCast(u -% (u >> @splat(63)));
        },
        else => unreachable,
    };
}
