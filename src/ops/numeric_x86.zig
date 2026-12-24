const std = @import("std");
const builtin = @import("builtin");

pub const llvm_x86 = builtin.zig_backend == .stage2_llvm and builtin.cpu.arch == .x86_64;
pub const has_sse2 = llvm_x86 and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse) and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
pub const has_sse41 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_1);
pub const has_avx = has_sse41 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx);
pub const has_avx2 = has_avx and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

const F32x4 = @Vector(4, f32);
const F32x8 = @Vector(8, f32);
const F64x2 = @Vector(2, f64);
const F64x4 = @Vector(4, f64);
const I32x4 = @Vector(4, i32);
const I32x8 = @Vector(8, i32);
const U32x4 = @Vector(4, u32);
const U32x8 = @Vector(8, u32);
const I64x2 = @Vector(2, i64);
const I64x4 = @Vector(4, i64);
const U64x2 = @Vector(2, u64);
const U64x4 = @Vector(4, u64);

const cmp_le: u8 = 2;
const cmp_unord: u8 = 3;
const cmp_ord: u8 = 7;
const round_nearest_no_exc: i32 = 8;

// Direct @extern calls avoid taking an intrinsic address in Debug locals.
inline fn cmpPs128(a: F32x4, b: F32x4, comptime imm: u8) F32x4 {
    return @extern(*const fn (F32x4, F32x4, u8) callconv(.c) F32x4, .{ .name = "llvm.x86.sse.cmp.ps" })(a, b, imm);
}
inline fn cmpPs256(a: F32x8, b: F32x8, comptime imm: u8) F32x8 {
    return @extern(*const fn (F32x8, F32x8, u8) callconv(.c) F32x8, .{ .name = "llvm.x86.avx.cmp.ps.256" })(a, b, imm);
}
inline fn cmpPd128(a: F64x2, b: F64x2, comptime imm: u8) F64x2 {
    return @extern(*const fn (F64x2, F64x2, u8) callconv(.c) F64x2, .{ .name = "llvm.x86.sse2.cmp.pd" })(a, b, imm);
}
inline fn cmpPd256(a: F64x4, b: F64x4, comptime imm: u8) F64x4 {
    return @extern(*const fn (F64x4, F64x4, u8) callconv(.c) F64x4, .{ .name = "llvm.x86.avx.cmp.pd.256" })(a, b, imm);
}

inline fn minPs128(a: F32x4, b: F32x4) F32x4 {
    return @extern(*const fn (F32x4, F32x4) callconv(.c) F32x4, .{ .name = "llvm.x86.sse.min.ps" })(a, b);
}
inline fn maxPs128(a: F32x4, b: F32x4) F32x4 {
    return @extern(*const fn (F32x4, F32x4) callconv(.c) F32x4, .{ .name = "llvm.x86.sse.max.ps" })(a, b);
}
inline fn minPs256(a: F32x8, b: F32x8) F32x8 {
    return @extern(*const fn (F32x8, F32x8) callconv(.c) F32x8, .{ .name = "llvm.x86.avx.min.ps.256" })(a, b);
}
inline fn maxPs256(a: F32x8, b: F32x8) F32x8 {
    return @extern(*const fn (F32x8, F32x8) callconv(.c) F32x8, .{ .name = "llvm.x86.avx.max.ps.256" })(a, b);
}
inline fn minPd128(a: F64x2, b: F64x2) F64x2 {
    return @extern(*const fn (F64x2, F64x2) callconv(.c) F64x2, .{ .name = "llvm.x86.sse2.min.pd" })(a, b);
}
inline fn maxPd128(a: F64x2, b: F64x2) F64x2 {
    return @extern(*const fn (F64x2, F64x2) callconv(.c) F64x2, .{ .name = "llvm.x86.sse2.max.pd" })(a, b);
}
inline fn minPd256(a: F64x4, b: F64x4) F64x4 {
    return @extern(*const fn (F64x4, F64x4) callconv(.c) F64x4, .{ .name = "llvm.x86.avx.min.pd.256" })(a, b);
}
inline fn maxPd256(a: F64x4, b: F64x4) F64x4 {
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

inline fn blendvPs128(a: F32x4, b: F32x4, mask: F32x4) F32x4 {
    return @extern(*const fn (F32x4, F32x4, F32x4) callconv(.c) F32x4, .{ .name = "llvm.x86.sse41.blendvps" })(a, b, mask);
}
inline fn blendvPs256(a: F32x8, b: F32x8, mask: F32x8) F32x8 {
    return @extern(*const fn (F32x8, F32x8, F32x8) callconv(.c) F32x8, .{ .name = "llvm.x86.avx.blendv.ps.256" })(a, b, mask);
}
inline fn blendvPd128(a: F64x2, b: F64x2, mask: F64x2) F64x2 {
    return @extern(*const fn (F64x2, F64x2, F64x2) callconv(.c) F64x2, .{ .name = "llvm.x86.sse41.blendvpd" })(a, b, mask);
}
inline fn blendvPd256(a: F64x4, b: F64x4, mask: F64x4) F64x4 {
    return @extern(*const fn (F64x4, F64x4, F64x4) callconv(.c) F64x4, .{ .name = "llvm.x86.avx.blendv.pd.256" })(a, b, mask);
}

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
inline fn psrlvQ256(a: U64x4, b: U64x4) U64x4 {
    return @extern(*const fn (U64x4, U64x4) callconv(.c) U64x4, .{ .name = "llvm.x86.avx2.psrlv.q.256" })(a, b);
}
inline fn psllvQ256(a: U64x4, b: U64x4) U64x4 {
    return @extern(*const fn (U64x4, U64x4) callconv(.c) U64x4, .{ .name = "llvm.x86.avx2.psllv.q.256" })(a, b);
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

// ---------------------------------------------------------------------------
// floatToIntSat (SSE2 / SSE4.1 / AVX / AVX2)
// ---------------------------------------------------------------------------

inline fn f32ToI32Chunk(comptime W: usize, v: @Vector(W, f32)) @Vector(W, i32) {
    @setFloatMode(.strict);
    const upper: @Vector(W, f32) = @splat(0x1p31);
    const cvt = if (W == 8) cvttPs2Dq256(v) else cvttPs2Dq128(v);
    const ge: @Vector(W, i32) = @bitCast(if (W == 8) cmpPs256(upper, v, cmp_le) else cmpPs128(upper, v, cmp_le));
    const ord: @Vector(W, i32) = @bitCast(if (W == 8) cmpPs256(v, v, cmp_ord) else cmpPs128(v, v, cmp_ord));
    // CVTTPS2DQ returns 0x80000000 for < -2^31, >= +2^31, and NaN.
    // XOR with (v >= 2^31) turns +overflow into 0x7fffffff; AND with ord zeros NaN.
    return (cvt ^ ge) & ord;
}

inline fn f32ToU32Chunk(comptime W: usize, v: @Vector(W, f32)) @Vector(W, u32) {
    @setFloatMode(.strict);
    const zero_f: @Vector(W, f32) = @splat(0.0);
    const p31: @Vector(W, f32) = @splat(0x1p31);
    const p32: @Vector(W, f32) = @splat(0x1p32);
    // MAXPS(v, 0.0) clamps all negative values AND NaN to +0.0 in one instruction.
    const x0 = if (W == 8) maxPs256(v, zero_f) else maxPs128(v, zero_f);
    const c0 = if (W == 8) cvttPs2Dq256(x0) else cvttPs2Dq128(x0);
    const c1 = if (W == 8) cvttPs2Dq256(x0 - p31) else cvttPs2Dq128(x0 - p31);
    const ov: @Vector(W, u32) = @bitCast(if (W == 8) cmpPs256(p32, x0, cmp_le) else cmpPs128(p32, x0, cmp_le));
    const mid: @Vector(W, u32) = if (comptime (W == 8 and has_avx2) or (W == 4 and has_sse41))
        @bitCast(c0 | @max(c1, @as(@Vector(W, i32), @splat(0))))
    else
        @bitCast(c0 | (c1 & (c0 >> @splat(31))));
    return mid | ov;
}

inline fn f64ToI32Chunk(comptime W: usize, v: @Vector(W, f64)) @Vector(W, i32) {
    @setFloatMode(.strict);
    const upper: @Vector(W, f64) = @splat(0x1p31);
    if (W == 4) {
        const cvt = cvttPd2Dq256(v);
        const ge64: @Vector(8, i32) = @bitCast(cmpPd256(upper, v, cmp_le));
        const ord64: @Vector(8, i32) = @bitCast(cmpPd256(v, v, cmp_ord));
        const ge = @shuffle(i32, ge64, undefined, [4]i32{ 0, 2, 4, 6 });
        const ord = @shuffle(i32, ord64, undefined, [4]i32{ 0, 2, 4, 6 });
        return (cvt ^ ge) & ord;
    } else {
        const cvt = @shuffle(i32, cvttPd2Dq128(v), undefined, [2]i32{ 0, 1 });
        const ge4: I32x4 = @bitCast(cmpPd128(upper, v, cmp_le));
        const ord4: I32x4 = @bitCast(cmpPd128(v, v, cmp_ord));
        const ge = @shuffle(i32, ge4, undefined, [2]i32{ 0, 2 });
        const ord = @shuffle(i32, ord4, undefined, [2]i32{ 0, 2 });
        return (cvt ^ ge) & ord;
    }
}

inline fn f64ToU32Chunk(comptime W: usize, v: @Vector(W, f64)) @Vector(W, u32) {
    @setFloatMode(.strict);
    const zero_d: @Vector(W, f64) = @splat(0.0);
    const max_u32: @Vector(W, f64) = @splat(4294967295.0);
    const p31: @Vector(W, f64) = @splat(0x1p31);
    const x0 = if (W == 4) maxPd256(v, zero_d) else maxPd128(v, zero_d);
    const x1 = if (W == 4) minPd256(x0, max_u32) else minPd128(x0, max_u32);
    const c0: @Vector(W, i32) = if (W == 4) cvttPd2Dq256(x1) else @shuffle(i32, cvttPd2Dq128(x1), undefined, [2]i32{ 0, 1 });
    const c1: @Vector(W, i32) = if (W == 4) cvttPd2Dq256(x1 - p31) else @shuffle(i32, cvttPd2Dq128(x1 - p31), undefined, [2]i32{ 0, 1 });
    return if (comptime has_sse41)
        @bitCast(c0 | @max(c1, @as(@Vector(W, i32), @splat(0))))
    else
        @bitCast(c0 | (c1 & (c0 >> @splat(31))));
}

inline fn f64ToI64Chunk(comptime W: usize, v: @Vector(W, f64)) @Vector(W, i64) {
    @setFloatMode(.strict);
    const upper: @Vector(W, f64) = @splat(0x1p63);
    if (W == 4) {
        const lo: F64x2 = @shuffle(f64, v, undefined, [2]i32{ 0, 1 });
        const hi: F64x2 = @shuffle(f64, v, undefined, [2]i32{ 2, 3 });
        const lo1: F64x2 = @shuffle(f64, lo, undefined, [2]i32{ 1, 0 });
        const hi1: F64x2 = @shuffle(f64, hi, undefined, [2]i32{ 1, 0 });
        const cvt: I64x4 = .{ cvttSd2Si64(lo), cvttSd2Si64(lo1), cvttSd2Si64(hi), cvttSd2Si64(hi1) };
        const ge: I64x4 = @bitCast(cmpPd256(upper, v, cmp_le));
        const ord: I64x4 = @bitCast(cmpPd256(v, v, cmp_ord));
        return (cvt ^ ge) & ord;
    } else {
        const v1: F64x2 = @shuffle(f64, v, undefined, [2]i32{ 1, 0 });
        const cvt: I64x2 = .{ cvttSd2Si64(v), cvttSd2Si64(v1) };
        const ge: I64x2 = @bitCast(cmpPd128(upper, v, cmp_le));
        const ord: I64x2 = @bitCast(cmpPd128(v, v, cmp_ord));
        return (cvt ^ ge) & ord;
    }
}

inline fn f64ToU64Chunk256(v: F64x4) U64x4 {
    @setFloatMode(.strict);
    const x0 = maxPd256(v, @splat(0.0));
    const bits: U64x4 = @bitCast(x0);
    const exp = bits >> @splat(52);
    const k1075_w: @Vector(16, u16) = @bitCast(@as(U64x4, @splat(1075)));
    const exp_w: @Vector(16, u16) = @bitCast(exp);
    const shift_r: U64x4 = @bitCast(k1075_w -| exp_w);
    const shift_l: U64x4 = @bitCast(exp_w -| k1075_w);
    const mant = (bits & @as(U64x4, @splat((@as(u64, 1) << 52) - 1))) | @as(U64x4, @splat(@as(u64, 1) << 52));
    const shifted = psllvQ256(psrlvQ256(mant, shift_r), shift_l);
    const ov: U64x4 = @bitCast(cmpPd256(@splat(0x1p64), x0, cmp_le));
    return shifted | ov;
}

inline fn f32ToSmallUnsignedChunk(comptime U: type, comptime W: usize, v: @Vector(W, f32)) @Vector(W, U) {
    @setFloatMode(.strict);
    const zero_f: @Vector(W, f32) = @splat(0.0);
    const max_f: @Vector(W, f32) = @splat(@floatFromInt(std.math.maxInt(U)));
    const x0 = if (W == 8) maxPs256(v, zero_f) else maxPs128(v, zero_f);
    const x1 = if (W == 8) minPs256(x0, max_f) else minPs128(x0, max_f);
    const cvt: @Vector(W, u32) = @bitCast(if (W == 8) cvttPs2Dq256(x1) else cvttPs2Dq128(x1));
    return @truncate(cvt);
}

pub fn supportsFloatToIntSat(comptime T: type, comptime U: type, comptime N: usize) bool {
    if (!has_sse2) return false;
    if (T == f32 and N >= 4) {
        return U == i32 or U == u32 or U == u8 or U == u16;
    }
    if (T == f64 and N >= 2) {
        if (U == i32 or U == u32 or U == i64) return true;
        if (U == u64 and has_avx2 and N >= 4) return true;
    }
    return false;
}

pub inline fn floatToIntSat(comptime T: type, comptime U: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, U) {
    @setFloatMode(.strict);
    if (T == f32) {
        const W: usize = if (comptime has_avx and N >= 8) 8 else 4;
        if (N == W) {
            return switch (U) {
                i32 => f32ToI32Chunk(W, value),
                u32 => f32ToU32Chunk(W, value),
                u8, u16 => f32ToSmallUnsignedChunk(U, W, value),
                else => unreachable,
            };
        }
        const chunks: [N / W]@Vector(W, f32) = @bitCast(value);
        var out: [N / W]@Vector(W, U) = undefined;
        inline for (0..N / W) |i| {
            out[i] = switch (U) {
                i32 => f32ToI32Chunk(W, chunks[i]),
                u32 => f32ToU32Chunk(W, chunks[i]),
                u8, u16 => f32ToSmallUnsignedChunk(U, W, chunks[i]),
                else => unreachable,
            };
        }
        return @bitCast(out);
    }
    if (T == f64) {
        if (U == u64) {
            if (N == 4) return f64ToU64Chunk256(value);
            const chunks: [N / 4]F64x4 = @bitCast(value);
            var out: [N / 4]U64x4 = undefined;
            inline for (0..N / 4) |i| out[i] = f64ToU64Chunk256(chunks[i]);
            return @bitCast(out);
        }
        const W: usize = if (comptime has_avx and N >= 4) 4 else 2;
        if (N == W) {
            return switch (U) {
                i32 => f64ToI32Chunk(W, value),
                u32 => f64ToU32Chunk(W, value),
                i64 => f64ToI64Chunk(W, value),
                else => unreachable,
            };
        }
        const chunks: [N / W]@Vector(W, f64) = @bitCast(value);
        var out: [N / W]@Vector(W, U) = undefined;
        inline for (0..N / W) |i| {
            out[i] = switch (U) {
                i32 => f64ToI32Chunk(W, chunks[i]),
                u32 => f64ToU32Chunk(W, chunks[i]),
                i64 => f64ToI64Chunk(W, chunks[i]),
                else => unreachable,
            };
        }
        return @bitCast(out);
    }
    unreachable;
}
