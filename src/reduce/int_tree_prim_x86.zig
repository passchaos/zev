//! Shared x86-64 SSE2/SSE4.1/SSE4.2/AVX2 signed saturating integer vector
//! primitives, pairwise vector reducers, and safe-widening bounds.
const std = @import("std");
const builtin = @import("builtin");
const wide = @import("saturating_x86_wide.zig");
const u16_x86 = @import("saturating_x86_u16.zig");
const wrapping_widen = @import("wrapping_widen.zig");

const llvm_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
pub const has_neon = builtin.cpu.arch == .aarch64 and builtin.cpu.arch.endian() == .little and
    builtin.zig_backend == .stage2_llvm and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
pub const has_sse2 = (llvm_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse2)) or has_neon;
pub const has_ssse3 = (llvm_x86 and has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3)) or has_neon;
pub const has_sse41 = (llvm_x86 and has_ssse3 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_1)) or has_neon;
pub const has_sse42 = (llvm_x86 and has_sse41 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2)) or has_neon;
pub const has_avx2 = llvm_x86 and has_sse42 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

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

pub const loadV = wide.loadV;
const pmaddWd128 = u16_x86.pmaddWd128;
const pmaddWd256 = u16_x86.pmaddWd256;

pub fn Vec128(comptime T: type) type {
    return @Vector(16 / @sizeOf(T), T);
}

pub fn Vec256(comptime T: type) type {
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

pub fn maxSafeWideningLen(comptime T: type, comptime Acc: type) usize {
    comptime {
        if (!wrapping_widen.supported(T, Acc)) return 0;
        const max_abs_t: u128 = if (@typeInfo(T).int.signedness == .signed)
            (@as(u128, 1) << (@bitSizeOf(T) - 1))
        else
            std.math.maxInt(T);
        const limit: u128 = @as(u128, @intCast(std.math.maxInt(Acc))) / max_abs_t;
        return @intCast(@min(limit, @as(u128, std.math.maxInt(usize))));
    }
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
    if (comptime has_neon) {
        const na = @import("../ops/narrow_sat_aarch64.zig").narrowSat(i16, u8, 8, a);
        const nb = @import("../ops/narrow_sat_aarch64.zig").narrowSat(i16, u8, 8, b);
        return std.simd.join(na, nb);
    }
    return @extern(*const fn (I16x8, I16x8) callconv(.c) U8x16, .{ .name = "llvm.x86.sse2.packuswb.128" })(a, b);
}

pub inline fn packuswb256(a: I16x16, b: I16x16) U8x32 {
    return @extern(*const fn (I16x16, I16x16) callconv(.c) U8x32, .{ .name = "llvm.x86.avx2.packuswb" })(a, b);
}

pub inline fn packssdw128(a: I32x4, b: I32x4) I16x8 {
    if (comptime has_neon) {
        const na = @import("../ops/narrow_sat_aarch64.zig").narrowSat(i32, i16, 4, a);
        const nb = @import("../ops/narrow_sat_aarch64.zig").narrowSat(i32, i16, 4, b);
        return std.simd.join(na, nb);
    }
    return @extern(*const fn (I32x4, I32x4) callconv(.c) I16x8, .{ .name = "llvm.x86.sse2.packssdw.128" })(a, b);
}

pub inline fn packssdw256(a: I32x8, b: I32x8) I16x16 {
    return @extern(*const fn (I32x8, I32x8) callconv(.c) I16x16, .{ .name = "llvm.x86.avx2.packssdw" })(a, b);
}

pub inline fn psadBw128(a: U8x16, b: U8x16) U64x2 {
    if (comptime has_neon) {
        return .{ @import("../intrinsics/aarch64.zig").sumU8(b), 0 };
    }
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

pub inline fn addPair(comptime T: type, ptr: [*]const T) T {
    if (comptime T == i64) return addSatI64(ptr[0], ptr[1]);
    return ptr[0] +| ptr[1];
}

// ============================================================================
// Generic Pairwise Saturating SIMD Reduction Primitives (i8 / i16 / i32 / i64)
// ============================================================================

pub inline fn pairAdd128(comptime T: type, a: Vec128(T), b: Vec128(T)) Vec128(T) {
    if (comptime T == i8) {
        if (comptime has_neon) {
            return @shuffle(i8, a, b, [16]i32{ 0, 2, 4, 6, 8, 10, 12, 14, -1, -3, -5, -7, -9, -11, -13, -15 }) +|
                @shuffle(i8, a, b, [16]i32{ 1, 3, 5, 7, 9, 11, 13, 15, -2, -4, -6, -8, -10, -12, -14, -16 });
        }
        const mask: U16x8 = @splat(0x00FF);
        const ua: U16x8 = @bitCast(a);
        const ub: U16x8 = @bitCast(b);
        const even: I8x16 = @bitCast(packuswb128(@bitCast(ua & mask), @bitCast(ub & mask)));
        const odd: I8x16 = @bitCast(packuswb128(@bitCast(ua >> @splat(8)), @bitCast(ub >> @splat(8))));
        return even +| odd;
    }
    if (comptime T == i16) {
        if (comptime has_neon) {
            return @shuffle(i16, a, b, [8]i32{ 0, 2, 4, 6, -1, -3, -5, -7 }) +|
                @shuffle(i16, a, b, [8]i32{ 1, 3, 5, 7, -2, -4, -6, -8 });
        }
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

pub inline fn inLanePairAdd256(comptime T: type, a: Vec256(T), b: Vec256(T)) Vec256(T) {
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

pub inline fn hsum128(comptime T: type, v: Vec128(T)) T {
    const V = Vec128(T);
    var s = v;
    comptime var shift: usize = @sizeOf(T);
    inline while (shift <= 8) : (shift *= 2) s = s +| shiftRightBytes128(V, s, shift);
    return s[0];
}

pub inline fn hsum256(comptime T: type, v: Vec256(T)) T {
    const V = Vec256(T);
    var s = v;
    comptime var shift: usize = @sizeOf(T);
    inline while (shift <= 8) : (shift *= 2) s = s +| shiftRightBytes256(V, s, shift);
    const r = lo128(T, s) +| hi128(T, s);
    return r[0];
}

pub inline fn reduce2Vecs256(comptime T: type, ptr: [*]const T) T {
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

pub inline fn reduce4Vecs256(comptime T: type, ptr: [*]const T) T {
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

pub inline fn reduce2Vecs128(comptime T: type, ptr: [*]const T) T {
    const V128 = Vec128(T);
    const N = 16 / @sizeOf(T);
    return hsum128(T, pairAdd128(T, loadV(V128, ptr), loadV(V128, ptr + N)));
}

pub inline fn reduce4Vecs128(comptime T: type, ptr: [*]const T) T {
    const V128 = Vec128(T);
    const N = 16 / @sizeOf(T);
    const p01 = pairAdd128(T, loadV(V128, ptr), loadV(V128, ptr + N));
    const p23 = pairAdd128(T, loadV(V128, ptr + 2 * N), loadV(V128, ptr + 3 * N));
    return hsum128(T, pairAdd128(T, p01, p23));
}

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
