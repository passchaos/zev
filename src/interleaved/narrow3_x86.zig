//! Fused 3-channel (RGB8 / RGB16) saturating-narrow interleaved x86 stores.
//!
//! By pairing `(R, G)` and `(B, ...)` directly inside `PACK*DW` / `PACK*WB`,
//! 16-bit->8-bit and 32-bit->16-bit narrowing keep every frame's three channels
//! inside the same 128-bit lane with zero cross-lane `VPERMQ`, and interleave
//! 16 frames in 7 `(V)PSHUFB` (128-bit) or 32 frames in 8 `VPSHUFB` (256-bit).
//! Explicit `(V)POR` / `VEXTRACTI128` keeps all shuffles and blends in the SIMD
//! integer domain with zero FP bypass stalls.

const std = @import("std");
const builtin = @import("builtin");
const nx = @import("narrow_x86.zig");

const is_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const has_ssse3 = is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3);
const has_avx = is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx);
const has_avx2 = is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

const Bytes16 = @Vector(16, u8);
const Bytes32 = @Vector(32, u8);
const Words2 = @Vector(2, u64);
const Words4 = @Vector(4, u64);

inline fn shuffleBytes16(value: Bytes16, indices: Bytes16) Bytes16 {
    if (comptime has_avx) {
        return asm ("vpshufb %[idx], %[val], %[res]"
            : [res] "=x" (-> Bytes16),
            : [val] "x" (value),
              [idx] "x" (indices),
        );
    }
    var res = value;
    asm ("pshufb %[idx], %[res]"
        : [res] "+x" (res),
        : [idx] "x" (indices),
    );
    return res;
}

inline fn shuffleBytes32(value: Bytes32, indices: Bytes32) Bytes32 {
    return asm ("vpshufb %[idx], %[val], %[res]"
        : [res] "=x" (-> Bytes32),
        : [val] "x" (value),
          [idx] "x" (indices),
    );
}

inline fn orBytes16(a: Bytes16, b: Bytes16) Bytes16 {
    if (comptime has_avx) {
        return asm ("vpor %[b], %[a], %[res]"
            : [res] "=x" (-> Bytes16),
            : [a] "x" (a),
              [b] "x" (b),
        );
    }
    var res = a;
    asm ("por %[b], %[res]"
        : [res] "+x" (res),
        : [b] "x" (b),
    );
    return res;
}

inline fn orBytes32(a: Bytes32, b: Bytes32) Bytes32 {
    return asm ("vpor %[b], %[a], %[res]"
        : [res] "=x" (-> Bytes32),
        : [a] "x" (a),
          [b] "x" (b),
    );
}

inline fn low128(v: Bytes32) Bytes16 {
    return @shuffle(u8, v, undefined, [16]i32{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 });
}

inline fn extractHi128(v: Bytes32) Bytes16 {
    return asm ("vextracti128 $1, %[v], %[res]"
        : [res] "=x" (-> Bytes16),
        : [v] "x" (v),
    );
}

inline fn storeHi128(dst: [*]u8, offset: usize, v: Bytes32) void {
    asm volatile ("vextracti128 $1, %[v], (%[p])"
        :
        : [v] "x" (v),
          [p] "r" (dst + offset),
        : .{ .memory = true });
}

inline fn permQ0213(v: Bytes32) Bytes32 {
    return @bitCast(@shuffle(u64, @as(Words4, @bitCast(v)), undefined, [4]i32{ 0, 2, 1, 3 }));
}

inline fn store16(dst: [*]u8, offset: usize, v: Bytes16) void {
    @as(*align(1) Bytes16, @ptrCast(dst + offset)).* = v;
}

fn remapQuad32(comptime m: [32]u8) Bytes32 {
    var out: [32]u8 = undefined;
    for (m, 0..) |idx, i| {
        out[i] = if (idx >= 0x80) idx else (idx & ~@as(u8, 0x0c)) | ((idx & 4) << 1) | ((idx & 8) >> 1);
    }
    return out;
}

fn addOffset32(comptime m: [32]u8, comptime delta: u8) [32]u8 {
    var out: [32]u8 = undefined;
    for (m, 0..) |idx, i| out[i] = if (idx >= 0x80) idx else idx + delta;
    return out;
}

fn wordMask16(comptime words: [8]i8) Bytes16 {
    var out: [16]u8 = undefined;
    for (words, 0..) |w, i| {
        if (w < 0) {
            out[2 * i] = 0x80;
            out[2 * i + 1] = 0x80;
        } else {
            const base: u8 = @intCast(w * 2);
            out[2 * i] = base;
            out[2 * i + 1] = base + 1;
        }
    }
    return out;
}

fn wordMask32(comptime lo: [8]i8, comptime hi: [8]i8) [32]u8 {
    const a: [16]u8 = wordMask16(lo);
    const b: [16]u8 = wordMask16(hi);
    return a ++ b;
}

// ------------------------------------------------------------------ RGB8 masks

const rgb8_rg_a_lo = [16]u8{ 0, 8, 0x80, 1, 9, 0x80, 2, 10, 0x80, 3, 11, 0x80, 4, 12, 0x80, 5 };
const rgb8_rg_a_hi = [16]u8{ 0x80, 3, 11, 0x80, 4, 12, 0x80, 5, 13, 0x80, 6, 14, 0x80, 7, 15, 0x80 };
const rgb8_b0_a_lo = [16]u8{ 0x80, 0x80, 0, 0x80, 0x80, 1, 0x80, 0x80, 2, 0x80, 0x80, 3, 0x80, 0x80, 4, 0x80 };
const rgb8_b0_a_hi = [16]u8{ 2, 0x80, 0x80, 3, 0x80, 0x80, 4, 0x80, 0x80, 5, 0x80, 0x80, 6, 0x80, 0x80, 7 };

const rgb8_rg_b_lo = [16]u8{ 13, 0x80, 6, 14, 0x80, 7, 15, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80 };
const rgb8_rg_b_hi = [16]u8{ 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0, 8, 0x80, 1, 9, 0x80, 2, 10 };
const rgb8_b0_b_lo = [16]u8{ 0x80, 5, 0x80, 0x80, 6, 0x80, 0x80, 7, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80 };
const rgb8_b0_b_hi = [16]u8{ 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0, 0x80, 0x80, 1, 0x80, 0x80 };

const rgb8_rg_a = rgb8_rg_a_lo ++ rgb8_rg_a_hi;
const rgb8_b0_a = rgb8_b0_a_lo ++ rgb8_b0_a_hi;
const rgb8_b1_a = addOffset32(rgb8_b0_a, 8);
const rgb8_rg_b = rgb8_rg_b_lo ++ rgb8_rg_b_hi;
const rgb8_b0_b = rgb8_b0_b_lo ++ rgb8_b0_b_hi;
const rgb8_b1_b = addOffset32(rgb8_b0_b, 8);

inline fn storeRgb8Packed8(dst: [*]u8, p_rg: Bytes16, p_b: Bytes16) void {
    const out0 = orBytes16(shuffleBytes16(p_rg, rgb8_rg_a_lo), shuffleBytes16(p_b, rgb8_b0_a_lo));
    const out1 = orBytes16(shuffleBytes16(p_rg, rgb8_rg_b_lo), shuffleBytes16(p_b, rgb8_b0_b_lo));
    store16(dst, 0, out0);
    @as(*align(1) u64, @ptrCast(dst + 16)).* = @as(Words2, @bitCast(out1))[0];
}

inline fn storeRgb8Packed16(dst: [*]u8, p0: Bytes16, p1: Bytes16, p2: Bytes16) void {
    const m1_p1: Bytes16 = .{ 0x80, 5, 0x80, 0x80, 6, 0x80, 0x80, 7, 8, 0x80, 0x80, 9, 0x80, 0x80, 10, 0x80 };
    const m1_p2: Bytes16 = .{ 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0, 8, 0x80, 1, 9, 0x80, 2 };
    const m2_p1: Bytes16 = .{ 0x80, 11, 0x80, 0x80, 12, 0x80, 0x80, 13, 0x80, 0x80, 14, 0x80, 0x80, 15, 0x80, 0x80 };
    const m2_p2: Bytes16 = .{ 10, 0x80, 3, 11, 0x80, 4, 12, 0x80, 5, 13, 0x80, 6, 14, 0x80, 7, 15 };
    store16(dst, 0, orBytes16(shuffleBytes16(p0, rgb8_rg_a_lo), shuffleBytes16(p1, rgb8_b0_a_lo)));
    store16(dst, 16, orBytes16(orBytes16(shuffleBytes16(p0, rgb8_rg_b_lo), shuffleBytes16(p1, m1_p1)), shuffleBytes16(p2, m1_p2)));
    store16(dst, 32, orBytes16(shuffleBytes16(p1, m2_p1), shuffleBytes16(p2, m2_p2)));
}

inline fn storeRgb8Packed32(comptime quad_order: bool, dst: [*]u8, q0: Bytes32, q1: Bytes32, q2: Bytes32) void {
    const m_rg_a: Bytes32 = if (quad_order) comptime remapQuad32(rgb8_rg_a) else rgb8_rg_a;
    const m_b0_a: Bytes32 = if (quad_order) comptime remapQuad32(rgb8_b0_a) else rgb8_b0_a;
    const m_b1_a: Bytes32 = if (quad_order) comptime remapQuad32(rgb8_b1_a) else rgb8_b1_a;
    const m_rg_b: Bytes32 = if (quad_order) comptime remapQuad32(rgb8_rg_b) else rgb8_rg_b;
    const m_b0_b: Bytes32 = if (quad_order) comptime remapQuad32(rgb8_b0_b) else rgb8_b0_b;
    const m_b1_b: Bytes32 = if (quad_order) comptime remapQuad32(rgb8_b1_b) else rgb8_b1_b;

    const t0 = orBytes32(shuffleBytes32(q0, m_rg_a), shuffleBytes32(q2, m_b0_a));
    const t1 = orBytes32(shuffleBytes32(q0, m_rg_b), shuffleBytes32(q2, m_b0_b));
    const t2 = orBytes32(shuffleBytes32(q1, m_rg_a), shuffleBytes32(q2, m_b1_a));
    const t3 = orBytes32(shuffleBytes32(q1, m_rg_b), shuffleBytes32(q2, m_b1_b));

    store16(dst, 0, low128(t0));
    store16(dst, 16, orBytes16(low128(t1), extractHi128(t1)));
    storeHi128(dst, 32, t0);
    store16(dst, 48, low128(t2));
    store16(dst, 64, orBytes16(low128(t3), extractHi128(t3)));
    storeHi128(dst, 80, t2);
}

// ----------------------------------------------------------------- RGB16 masks

const rgb16_rg_a = wordMask32(.{ 0, 4, -1, 1, 5, -1, 2, 6 }, .{ 5, -1, 2, 6, -1, 3, 7, -1 });
const rgb16_b0_a = wordMask32(.{ -1, -1, 0, -1, -1, 1, -1, -1 }, .{ -1, 1, -1, -1, 2, -1, -1, 3 });
const rgb16_b1_a = addOffset32(rgb16_b0_a, 8);
const rgb16_rg_b = wordMask32(.{ -1, 3, 7, -1, -1, -1, -1, -1 }, .{ -1, -1, -1, -1, 0, 4, -1, 1 });
const rgb16_b0_b = wordMask32(.{ 2, -1, -1, 3, -1, -1, -1, -1 }, .{ -1, -1, -1, -1, -1, -1, 0, -1 });
const rgb16_b1_b = addOffset32(rgb16_b0_b, 8);

inline fn storeRgb16Packed4(dst: [*]u8, p_rg: Bytes16, p_b: Bytes16) void {
    const m_rg0 = comptime wordMask16(.{ 0, 4, -1, 1, 5, -1, 2, 6 });
    const m_b0 = comptime wordMask16(.{ -1, -1, 0, -1, -1, 1, -1, -1 });
    const m_rg1 = comptime wordMask16(.{ -1, 3, 7, -1, -1, -1, -1, -1 });
    const m_b1 = comptime wordMask16(.{ 2, -1, -1, 3, -1, -1, -1, -1 });
    const out0 = orBytes16(shuffleBytes16(p_rg, m_rg0), shuffleBytes16(p_b, m_b0));
    const out1 = orBytes16(shuffleBytes16(p_rg, m_rg1), shuffleBytes16(p_b, m_b1));
    store16(dst, 0, out0);
    @as(*align(1) u64, @ptrCast(dst + 16)).* = @as(Words2, @bitCast(out1))[0];
}

inline fn storeRgb16Packed8(dst: [*]u8, p0: Bytes16, p1: Bytes16, p2: Bytes16) void {
    const m0_p0 = comptime wordMask16(.{ 0, 4, -1, 1, 5, -1, 2, 6 });
    const m0_p1 = comptime wordMask16(.{ -1, -1, 0, -1, -1, 1, -1, -1 });
    const m1_p0 = comptime wordMask16(.{ -1, 3, 7, -1, -1, -1, -1, -1 });
    const m1_p1 = comptime wordMask16(.{ 2, -1, -1, 3, 4, -1, -1, 5 });
    const m1_p2 = comptime wordMask16(.{ -1, -1, -1, -1, -1, 0, 4, -1 });
    const m2_p1 = comptime wordMask16(.{ -1, -1, 6, -1, -1, 7, -1, -1 });
    const m2_p2 = comptime wordMask16(.{ 1, 5, -1, 2, 6, -1, 3, 7 });
    store16(dst, 0, orBytes16(shuffleBytes16(p0, m0_p0), shuffleBytes16(p1, m0_p1)));
    store16(dst, 16, orBytes16(orBytes16(shuffleBytes16(p0, m1_p0), shuffleBytes16(p1, m1_p1)), shuffleBytes16(p2, m1_p2)));
    store16(dst, 32, orBytes16(shuffleBytes16(p1, m2_p1), shuffleBytes16(p2, m2_p2)));
}

inline fn storeRgb16Packed16(dst: [*]u8, q0: Bytes32, q1: Bytes32, q2: Bytes32) void {
    const t0 = orBytes32(shuffleBytes32(q0, rgb16_rg_a), shuffleBytes32(q2, rgb16_b0_a));
    const t1 = orBytes32(shuffleBytes32(q0, rgb16_rg_b), shuffleBytes32(q2, rgb16_b0_b));
    const t2 = orBytes32(shuffleBytes32(q1, rgb16_rg_a), shuffleBytes32(q2, rgb16_b1_a));
    const t3 = orBytes32(shuffleBytes32(q1, rgb16_rg_b), shuffleBytes32(q2, rgb16_b1_b));

    store16(dst, 0, low128(t0));
    store16(dst, 16, orBytes16(low128(t1), extractHi128(t1)));
    storeHi128(dst, 32, t0);
    store16(dst, 48, low128(t2));
    store16(dst, 64, orBytes16(low128(t3), extractHi128(t3)));
    storeHi128(dst, 80, t2);
}

// ---------------------------------------------------------------- entry points

pub fn supported(comptime T: type, comptime U: type, comptime N: usize) bool {
    if (!has_ssse3) return false;
    const sb = @bitSizeOf(T);
    const tb = @bitSizeOf(U);
    if (has_avx2) {
        if (sb == 16 and tb == 8) return N >= 8;
        if (sb == 32 and tb == 8) return N >= 8;
        if (sb == 32 and tb == 16) return N >= 4;
    }
    return T == u32 and tb == 8 and N >= 8;
}

pub fn store3(comptime T: type, comptime U: type, comptime N: usize, dst: [*]u8, values: [3]@Vector(N, T)) void {
    if (comptime @bitSizeOf(T) == 16 and @bitSizeOf(U) == 8) {
        if (comptime has_avx2 and N >= 32) {
            const c: [3][N / 32][2]@Vector(16, T) = .{ @bitCast(values[0]), @bitCast(values[1]), @bitCast(values[2]) };
            inline for (0..N / 32) |i| {
                const q0 = nx.satBytes(U, 16, nx.satWords16(T, U, 16, c[0][i][0]), nx.satWords16(T, U, 16, c[1][i][0]));
                const q1 = nx.satBytes(U, 16, nx.satWords16(T, U, 16, c[0][i][1]), nx.satWords16(T, U, 16, c[1][i][1]));
                const q2 = nx.satBytes(U, 16, nx.satWords16(T, U, 16, c[2][i][0]), nx.satWords16(T, U, 16, c[2][i][1]));
                storeRgb8Packed32(false, dst + i * 96, q0, q1, q2);
            }
            return;
        }
        if (comptime N == 8) {
            const p_rg = nx.satBytes(U, 8, nx.satWords16(T, U, 8, values[0]), nx.satWords16(T, U, 8, values[1]));
            const b8 = nx.satWords16(T, U, 8, values[2]);
            storeRgb8Packed8(dst, p_rg, nx.satBytes(U, 8, b8, b8));
            return;
        }
        const c: [3][N / 16][2]@Vector(8, T) = .{ @bitCast(values[0]), @bitCast(values[1]), @bitCast(values[2]) };
        inline for (0..N / 16) |i| {
            const p0 = nx.satBytes(U, 8, nx.satWords16(T, U, 8, c[0][i][0]), nx.satWords16(T, U, 8, c[1][i][0]));
            const p1 = nx.satBytes(U, 8, nx.satWords16(T, U, 8, c[2][i][0]), nx.satWords16(T, U, 8, c[0][i][1]));
            const p2 = nx.satBytes(U, 8, nx.satWords16(T, U, 8, c[1][i][1]), nx.satWords16(T, U, 8, c[2][i][1]));
            storeRgb8Packed16(dst + i * 48, p0, p1, p2);
        }
        return;
    }
    if (comptime @bitSizeOf(T) == 32 and @bitSizeOf(U) == 8) {
        if (comptime has_avx2 and N >= 32) {
            const c: [3][N / 32][4]@Vector(8, T) = .{ @bitCast(values[0]), @bitCast(values[1]), @bitCast(values[2]) };
            inline for (0..N / 32) |i| {
                const wrg0 = nx.satWords32ForByte(T, U, 8, c[0][i][0], c[1][i][0]);
                const wrg1 = nx.satWords32ForByte(T, U, 8, c[0][i][1], c[1][i][1]);
                const wrg2 = nx.satWords32ForByte(T, U, 8, c[0][i][2], c[1][i][2]);
                const wrg3 = nx.satWords32ForByte(T, U, 8, c[0][i][3], c[1][i][3]);
                const wb02 = nx.satWords32ForByte(T, U, 8, c[2][i][0], c[2][i][2]);
                const wb13 = nx.satWords32ForByte(T, U, 8, c[2][i][1], c[2][i][3]);
                const q0 = permQ0213(nx.satBytes(U, 16, wrg0, wrg1));
                const q1 = permQ0213(nx.satBytes(U, 16, wrg2, wrg3));
                const q2 = permQ0213(nx.satBytes(U, 16, wb02, wb13));
                storeRgb8Packed32(true, dst + i * 96, q0, q1, q2);
            }
            return;
        }
        if (comptime N == 8) {
            const r: [2]@Vector(4, T) = @bitCast(values[0]);
            const g: [2]@Vector(4, T) = @bitCast(values[1]);
            const b: [2]@Vector(4, T) = @bitCast(values[2]);
            const wr = nx.satWords32ForByte(T, U, 4, r[0], r[1]);
            const wg = nx.satWords32ForByte(T, U, 4, g[0], g[1]);
            const wb = nx.satWords32ForByte(T, U, 4, b[0], b[1]);
            storeRgb8Packed8(dst, nx.satBytes(U, 8, wr, wg), nx.satBytes(U, 8, wb, wb));
            return;
        }
        const c: [3][N / 16][4]@Vector(4, T) = .{ @bitCast(values[0]), @bitCast(values[1]), @bitCast(values[2]) };
        inline for (0..N / 16) |i| {
            const p0 = nx.satBytes(U, 8, nx.satWords32ForByte(T, U, 4, c[0][i][0], c[0][i][1]), nx.satWords32ForByte(T, U, 4, c[1][i][0], c[1][i][1]));
            const p1 = nx.satBytes(U, 8, nx.satWords32ForByte(T, U, 4, c[2][i][0], c[2][i][1]), nx.satWords32ForByte(T, U, 4, c[0][i][2], c[0][i][3]));
            const p2 = nx.satBytes(U, 8, nx.satWords32ForByte(T, U, 4, c[1][i][2], c[1][i][3]), nx.satWords32ForByte(T, U, 4, c[2][i][2], c[2][i][3]));
            storeRgb8Packed16(dst + i * 48, p0, p1, p2);
        }
        return;
    }
    // 32-bit -> 16-bit (AVX2)
    if (comptime has_avx2 and N >= 16) {
        const c: [3][N / 16][2]@Vector(8, T) = .{ @bitCast(values[0]), @bitCast(values[1]), @bitCast(values[2]) };
        inline for (0..N / 16) |i| {
            const q0: Bytes32 = @bitCast(nx.satWords32(T, U, 8, c[0][i][0], c[1][i][0]));
            const q1: Bytes32 = @bitCast(nx.satWords32(T, U, 8, c[0][i][1], c[1][i][1]));
            const q2: Bytes32 = @bitCast(nx.satWords32(T, U, 8, c[2][i][0], c[2][i][1]));
            storeRgb16Packed16(dst + i * 96, q0, q1, q2);
        }
        return;
    }
    if (comptime N == 4) {
        const p_rg: Bytes16 = @bitCast(nx.satWords32(T, U, 4, values[0], values[1]));
        const p_b: Bytes16 = @bitCast(nx.satWords32(T, U, 4, values[2], values[2]));
        storeRgb16Packed4(dst, p_rg, p_b);
        return;
    }
    const c: [3][N / 8][2]@Vector(4, T) = .{ @bitCast(values[0]), @bitCast(values[1]), @bitCast(values[2]) };
    inline for (0..N / 8) |i| {
        const p0: Bytes16 = @bitCast(nx.satWords32(T, U, 4, c[0][i][0], c[1][i][0]));
        const p1: Bytes16 = @bitCast(nx.satWords32(T, U, 4, c[2][i][0], c[0][i][1]));
        const p2: Bytes16 = @bitCast(nx.satWords32(T, U, 4, c[1][i][1], c[2][i][1]));
        storeRgb16Packed8(dst + i * 48, p0, p1, p2);
    }
}
