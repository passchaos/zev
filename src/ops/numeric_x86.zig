const std = @import("std");
const builtin = @import("builtin");

pub const llvm_x86 = builtin.zig_backend == .stage2_llvm and builtin.cpu.arch == .x86_64;
pub const has_sse2 = llvm_x86 and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse) and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
pub const has_sse41 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_1);
pub const has_sse42 = has_sse41 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2);
pub const has_avx = has_sse42 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx);
pub const has_avx2 = has_avx and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);
pub const has_fma = has_avx and std.Target.x86.featureSetHas(builtin.cpu.features, .fma);

pub const F32x4 = @Vector(4, f32);
pub const F32x8 = @Vector(8, f32);
pub const F64x2 = @Vector(2, f64);
pub const F64x4 = @Vector(4, f64);

pub const cmp_le: u8 = 2;
pub const cmp_unord: u8 = 3;
pub const cmp_ord: u8 = 7;
const round_nearest_no_exc: i32 = 8;

// Direct @extern calls avoid taking an intrinsic address in Debug locals.
pub inline fn cmpPs128(a: F32x4, b: F32x4, comptime imm: u8) F32x4 {
    return @extern(*const fn (F32x4, F32x4, u8) callconv(.c) F32x4, .{ .name = "llvm.x86.sse.cmp.ps" })(a, b, imm);
}
pub inline fn cmpPs256(a: F32x8, b: F32x8, comptime imm: u8) F32x8 {
    return @extern(*const fn (F32x8, F32x8, u8) callconv(.c) F32x8, .{ .name = "llvm.x86.avx.cmp.ps.256" })(a, b, imm);
}
pub inline fn cmpPd128(a: F64x2, b: F64x2, comptime imm: u8) F64x2 {
    return @extern(*const fn (F64x2, F64x2, u8) callconv(.c) F64x2, .{ .name = "llvm.x86.sse2.cmp.pd" })(a, b, imm);
}
pub inline fn cmpPd256(a: F64x4, b: F64x4, comptime imm: u8) F64x4 {
    return @extern(*const fn (F64x4, F64x4, u8) callconv(.c) F64x4, .{ .name = "llvm.x86.avx.cmp.pd.256" })(a, b, imm);
}

pub inline fn minPs128(a: F32x4, b: F32x4) F32x4 {
    return @extern(*const fn (F32x4, F32x4) callconv(.c) F32x4, .{ .name = "llvm.x86.sse.min.ps" })(a, b);
}
pub inline fn maxPs128(a: F32x4, b: F32x4) F32x4 {
    return @extern(*const fn (F32x4, F32x4) callconv(.c) F32x4, .{ .name = "llvm.x86.sse.max.ps" })(a, b);
}
pub inline fn minPs256(a: F32x8, b: F32x8) F32x8 {
    return @extern(*const fn (F32x8, F32x8) callconv(.c) F32x8, .{ .name = "llvm.x86.avx.min.ps.256" })(a, b);
}
pub inline fn maxPs256(a: F32x8, b: F32x8) F32x8 {
    return @extern(*const fn (F32x8, F32x8) callconv(.c) F32x8, .{ .name = "llvm.x86.avx.max.ps.256" })(a, b);
}
pub inline fn minPd128(a: F64x2, b: F64x2) F64x2 {
    return @extern(*const fn (F64x2, F64x2) callconv(.c) F64x2, .{ .name = "llvm.x86.sse2.min.pd" })(a, b);
}
pub inline fn maxPd128(a: F64x2, b: F64x2) F64x2 {
    return @extern(*const fn (F64x2, F64x2) callconv(.c) F64x2, .{ .name = "llvm.x86.sse2.max.pd" })(a, b);
}
pub inline fn minPd256(a: F64x4, b: F64x4) F64x4 {
    return @extern(*const fn (F64x4, F64x4) callconv(.c) F64x4, .{ .name = "llvm.x86.avx.min.pd.256" })(a, b);
}
pub inline fn maxPd256(a: F64x4, b: F64x4) F64x4 {
    return @extern(*const fn (F64x4, F64x4) callconv(.c) F64x4, .{ .name = "llvm.x86.avx.max.pd.256" })(a, b);
}

inline fn roundPs128(v: F32x4) F32x4 {
    return @extern(*const fn (F32x4, i32) callconv(.c) F32x4, .{ .name = "llvm.x86.sse41.round.ps" })(v, round_nearest_no_exc);
}
inline fn roundPs256(v: F32x8) F32x8 {
    return @extern(*const fn (F32x8, i32) callconv(.c) F32x8, .{ .name = "llvm.x86.avx.round.ps.256" })(v, round_nearest_no_exc);
}
inline fn roundPd128(v: F64x2) F64x2 {
    return @extern(*const fn (F64x2, i32) callconv(.c) F64x2, .{ .name = "llvm.x86.sse41.round.pd" })(v, round_nearest_no_exc);
}
inline fn roundPd256(v: F64x4) F64x4 {
    return @extern(*const fn (F64x4, i32) callconv(.c) F64x4, .{ .name = "llvm.x86.avx.round.pd.256" })(v, round_nearest_no_exc);
}

pub inline fn blendvPs128(a: F32x4, b: F32x4, mask: F32x4) F32x4 {
    return @extern(*const fn (F32x4, F32x4, F32x4) callconv(.c) F32x4, .{ .name = "llvm.x86.sse41.blendvps" })(a, b, mask);
}
pub inline fn blendvPs256(a: F32x8, b: F32x8, mask: F32x8) F32x8 {
    return @extern(*const fn (F32x8, F32x8, F32x8) callconv(.c) F32x8, .{ .name = "llvm.x86.avx.blendv.ps.256" })(a, b, mask);
}
pub inline fn blendvPd128(a: F64x2, b: F64x2, mask: F64x2) F64x2 {
    return @extern(*const fn (F64x2, F64x2, F64x2) callconv(.c) F64x2, .{ .name = "llvm.x86.sse41.blendvpd" })(a, b, mask);
}
pub inline fn blendvPd256(a: F64x4, b: F64x4, mask: F64x4) F64x4 {
    return @extern(*const fn (F64x4, F64x4, F64x4) callconv(.c) F64x4, .{ .name = "llvm.x86.avx.blendv.pd.256" })(a, b, mask);
}

// ---------------------------------------------------------------------------
// roundTiesEven (SSE4.1 / AVX)
// VROUNDPS/VROUNDPD $0x8 executes exact IEEE round-to-nearest-even without
// consulting or altering MXCSR, preserving -0.0, +0.0, +-inf, large integers,
// and qNaN payloads. Because hardware ROUND quiets sNaN, blend the original
// bits back on NaN lanes via CMPORD + BLENDV to keep Zev's exact NaN contract.
// ---------------------------------------------------------------------------

inline fn roundChunk(comptime T: type, comptime W: usize, v: @Vector(W, T)) @Vector(W, T) {
    @setFloatMode(.strict);
    if (T == f32 and W == 8) return blendvPs256(v, roundPs256(v), cmpPs256(v, v, cmp_ord));
    if (T == f32 and W == 4) return blendvPs128(v, roundPs128(v), cmpPs128(v, v, cmp_ord));
    if (T == f64 and W == 4) return blendvPd256(v, roundPd256(v), cmpPd256(v, v, cmp_ord));
    if (T == f64 and W == 2) return blendvPd128(v, roundPd128(v), cmpPd128(v, v, cmp_ord));
    unreachable;
}

pub inline fn roundTiesEven(comptime T: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, T) {
    @setFloatMode(.strict);
    const wide: usize = if (T == f32) 8 else 4;
    const narrow: usize = if (T == f32) 4 else 2;
    if (comptime has_avx and N >= wide) {
        if (N == wide) return roundChunk(T, wide, value);
        const chunks: [N / wide]@Vector(wide, T) = @bitCast(value);
        var out: [N / wide]@Vector(wide, T) = undefined;
        inline for (0..N / wide) |i| out[i] = roundChunk(T, wide, chunks[i]);
        return @bitCast(out);
    }
    if (comptime N >= narrow) {
        if (N == narrow) return roundChunk(T, narrow, value);
        const chunks: [N / narrow]@Vector(narrow, T) = @bitCast(value);
        var out: [N / narrow]@Vector(narrow, T) = undefined;
        inline for (0..N / narrow) |i| out[i] = roundChunk(T, narrow, chunks[i]);
        return @bitCast(out);
    }
    // Sub-128-bit vector (N < narrow): widen, round, slice back.
    const pad_mask = comptime blk: {
        var m: [narrow]i32 = undefined;
        for (&m, 0..) |*slot, i| slot.* = @intCast(i % N);
        break :blk m;
    };
    const cut_mask = comptime blk: {
        var m: [N]i32 = undefined;
        for (&m, 0..) |*slot, i| slot.* = @intCast(i);
        break :blk m;
    };
    const padded = @shuffle(T, value, undefined, pad_mask);
    return @shuffle(T, roundChunk(T, narrow, padded), undefined, cut_mask);
}

// ---------------------------------------------------------------------------
// minNumber / maxNumber (SSE2 / AVX)
// On x86, MIN(a, b) returns b when a >= b or either operand is NaN.
// Combining MIN(a, b) and MIN(b, a) via bitwise OR (min) or AND (max) yields
// exact signed-zero ordering (-0 < +0) and exact single-NaN ignoring without
// VBLENDV, then fills canonical quiet NaN only where both inputs are NaN.
// ---------------------------------------------------------------------------

inline fn minNumberChunk(comptime T: type, comptime W: usize, a: @Vector(W, T), b: @Vector(W, T)) @Vector(W, T) {
    @setFloatMode(.strict);
    const U = @Int(.unsigned, @bitSizeOf(T));
    const Bits = @Vector(W, U);
    const qnan: Bits = @splat(@bitCast(std.math.nan(T)));
    const m1: Bits = @bitCast(if (T == f32 and W == 8) minPs256(a, b) else if (T == f32) minPs128(a, b) else if (W == 4) minPd256(a, b) else minPd128(a, b));
    const m2: Bits = @bitCast(if (T == f32 and W == 8) minPs256(b, a) else if (T == f32) minPs128(b, a) else if (W == 4) minPd256(b, a) else minPd128(b, a));
    const a_ord: Bits = @bitCast(if (T == f32 and W == 8) cmpPs256(a, a, cmp_ord) else if (T == f32) cmpPs128(a, a, cmp_ord) else if (W == 4) cmpPd256(a, a, cmp_ord) else cmpPd128(a, a, cmp_ord));
    const b_ord: Bits = @bitCast(if (T == f32 and W == 8) cmpPs256(b, b, cmp_ord) else if (T == f32) cmpPs128(b, b, cmp_ord) else if (W == 4) cmpPd256(b, b, cmp_ord) else cmpPd128(b, b, cmp_ord));
    const res0 = (m1 & b_ord) | (m2 & a_ord);
    const both_nan_qnan = (~(a_ord | b_ord)) & qnan;
    return @bitCast(res0 | both_nan_qnan);
}

inline fn maxNumberChunk(comptime T: type, comptime W: usize, a: @Vector(W, T), b: @Vector(W, T)) @Vector(W, T) {
    @setFloatMode(.strict);
    const U = @Int(.unsigned, @bitSizeOf(T));
    const Bits = @Vector(W, U);
    const not_qnan: Bits = @splat(~@as(U, @bitCast(std.math.nan(T))));
    const m1: Bits = @bitCast(if (T == f32 and W == 8) maxPs256(a, b) else if (T == f32) maxPs128(a, b) else if (W == 4) maxPd256(a, b) else maxPd128(a, b));
    const m2: Bits = @bitCast(if (T == f32 and W == 8) maxPs256(b, a) else if (T == f32) maxPs128(b, a) else if (W == 4) maxPd256(b, a) else maxPd128(b, a));
    const a_nan: Bits = @bitCast(if (T == f32 and W == 8) cmpPs256(a, a, cmp_unord) else if (T == f32) cmpPs128(a, a, cmp_unord) else if (W == 4) cmpPd256(a, a, cmp_unord) else cmpPd128(a, a, cmp_unord));
    const b_nan: Bits = @bitCast(if (T == f32 and W == 8) cmpPs256(b, b, cmp_unord) else if (T == f32) cmpPs128(b, b, cmp_unord) else if (W == 4) cmpPd256(b, b, cmp_unord) else cmpPd128(b, b, cmp_unord));
    const res0 = (m1 | b_nan) & (m2 | a_nan);
    const clear = a_nan & (b_nan & not_qnan);
    return @bitCast(res0 & ~clear);
}

pub inline fn minMaxNumber(comptime is_max: bool, comptime T: type, comptime N: usize, a: @Vector(N, T), b: @Vector(N, T)) @Vector(N, T) {
    @setFloatMode(.strict);
    const wide: usize = if (T == f32) 8 else 4;
    const narrow: usize = if (T == f32) 4 else 2;
    if (comptime has_avx and N >= wide) {
        if (N == wide) return if (is_max) maxNumberChunk(T, wide, a, b) else minNumberChunk(T, wide, a, b);
        const ca: [N / wide]@Vector(wide, T) = @bitCast(a);
        const cb: [N / wide]@Vector(wide, T) = @bitCast(b);
        var out: [N / wide]@Vector(wide, T) = undefined;
        inline for (0..N / wide) |i| out[i] = if (is_max) maxNumberChunk(T, wide, ca[i], cb[i]) else minNumberChunk(T, wide, ca[i], cb[i]);
        return @bitCast(out);
    }
    if (comptime N >= narrow) {
        if (N == narrow) return if (is_max) maxNumberChunk(T, narrow, a, b) else minNumberChunk(T, narrow, a, b);
        const ca: [N / narrow]@Vector(narrow, T) = @bitCast(a);
        const cb: [N / narrow]@Vector(narrow, T) = @bitCast(b);
        var out: [N / narrow]@Vector(narrow, T) = undefined;
        inline for (0..N / narrow) |i| out[i] = if (is_max) maxNumberChunk(T, narrow, ca[i], cb[i]) else minNumberChunk(T, narrow, ca[i], cb[i]);
        return @bitCast(out);
    }
    unreachable;
}
