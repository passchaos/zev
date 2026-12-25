const std = @import("std");

const Bytes16 = @Vector(16, u8);
const Bytes32 = @Vector(32, u8);
const Words16 = @Vector(16, u16);
const Dwords8 = @Vector(8, u32);
const Qwords4 = @Vector(4, u64);
const Floats8 = @Vector(8, f32);
const Doubles4 = @Vector(4, f64);

const pair_128_mask = blk: {
    var m: [32]i32 = undefined;
    for (0..16) |i| {
        m[i] = @intCast(i);
        m[i + 16] = ~@as(i32, @intCast(i));
    }
    break :blk m;
};

/// Loads two 16-byte halves into the low and high 128-bit lanes of a YMM vector.
/// Lowers to `vmovdqu xmm` + `vinserti128 $1, m128` (0 Port-5 uops on P-cores,
/// no 4-uop `vperm2i128` on E-cores) while staying strictly within [lo_off..lo_off+16)
/// and [hi_off..hi_off+16).
pub inline fn loadPair128(comptime V: type, base: [*]const u8, comptime lo_off: usize, comptime hi_off: usize) V {
    const lo: Bytes16 = @as(*align(1) const Bytes16, @ptrCast(base + lo_off)).*;
    const hi: Bytes16 = @as(*align(1) const Bytes16, @ptrCast(base + hi_off)).*;
    return @bitCast(@shuffle(u8, lo, hi, pair_128_mask));
}

/// Same as loadPair128 for the final 16-byte chunk of a block (hi_off == total - 16).
/// Loads hi via a separate 16-byte vmovdqu into an XMM register before vinserti128
/// so QEMU 8.2 TCG (which overreads 32 bytes on memory-form vinserti128) never faults
/// at a trailing PROT_NONE guard page while keeping exact memory-dependence tracking.
pub inline fn loadPair128Last(comptime V: type, base: [*]const u8, comptime lo_off: usize, comptime hi_off: usize) V {
    const lo: Bytes16 = @as(*align(1) const Bytes16, @ptrCast(base + lo_off)).*;
    const hi: Bytes16 = @as(*align(1) const Bytes16, @ptrCast(base + hi_off)).*;
    const undef: Bytes16 = undefined;
    const wide_lo: Bytes32 = @shuffle(u8, lo, undef, pair_128_mask);
    return @bitCast(asm ("vinserti128 $1, %[hi], %[lo], %[r]"
        : [r] "=x" (-> Bytes32),
        : [lo] "x" (wide_lo),
          [hi] "x" (hi),
    ));
}

inline fn store32(base: [*]u8, comptime off: usize, val: anytype) void {
    const V = @TypeOf(val);
    @as(*align(1) V, @ptrCast(base + off)).* = val;
}

// ============================================================================
// 256-bit AVX2 primitives (non-volatile asm prevents InstCombine from folding
// multi-stage transposes into scalar byte/word/dword stack copies).
// Uses integer `vpunpck*` across all element types (including f32/f64) since
// interleaved load/store is a bit-exact layout transpose and avoids Port-5-only
// FP unpack bottlenecks on Intel P-cores.
// ============================================================================

inline fn v256Bin(comptime op: []const u8, comptime V: type, a: V, b: V) V {
    return asm (op ++ " %[b], %[a], %[r]"
        : [r] "=x" (-> V),
        : [a] "x" (a),
          [b] "x" (b),
    );
}

inline fn v256BinImm(comptime op: []const u8, comptime imm: u8, comptime V: type, a: V, b: V) V {
    return asm (op ++ " $" ++ std.fmt.comptimePrint("0x{x}", .{imm}) ++ ", %[b], %[a], %[r]"
        : [r] "=x" (-> V),
        : [a] "x" (a),
          [b] "x" (b),
    );
}

/// Combines low 128-bit lanes `[lo(a) | lo(b)]` via `vinserti128 $1` (1 uop on E-cores
/// vs 4 uops for `vperm2i128 $0x20`).
pub inline fn combineLo128(comptime V: type, a: V, b: V) V {
    const b_bytes: Bytes32 = @bitCast(b);
    const b_lo: Bytes16 = @shuffle(u8, b_bytes, undefined, [16]i32{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 });
    return asm ("vinserti128 $1, %[b_lo], %[a], %[r]"
        : [r] "=x" (-> V),
        : [a] "x" (a),
          [b_lo] "x" (b_lo),
    );
}

/// Combines high 128-bit lanes `[hi(a) | hi(b)]` via `vperm2i128 $0x31`.
pub inline fn combineHi128(comptime V: type, a: V, b: V) V {
    return v256BinImm("vperm2i128", 0x31, V, a, b);
}

inline fn vpshufb256(data: Bytes32, mask: Bytes32) Bytes32 {
    return v256Bin("vpshufb", Bytes32, data, mask);
}

inline fn vpermd256(data: Dwords8, idx: Dwords8) Dwords8 {
    // AT&T syntax: vpermd src2(data), src1(idx), dst.
    return asm ("vpermd %[data], %[idx], %[r]"
        : [r] "=x" (-> Dwords8),
        : [idx] "x" (idx),
          [data] "x" (data),
    );
}

inline fn vpackuswb256(a: Words16, b: Words16) Bytes32 {
    return asm ("vpackuswb %[b], %[a], %[r]"
        : [r] "=x" (-> Bytes32),
        : [a] "x" (a),
          [b] "x" (b),
    );
}

inline fn vpackusdw256(a: Dwords8, b: Dwords8) Words16 {
    return asm ("vpackusdw %[b], %[a], %[r]"
        : [r] "=x" (-> Words16),
        : [a] "x" (a),
          [b] "x" (b),
    );
}

inline fn vpunpckLo(comptime elem_bytes: usize, a: anytype, b: @TypeOf(a)) @TypeOf(a) {
    const V = @TypeOf(a);
    return switch (elem_bytes) {
        1 => v256Bin("vpunpcklbw", V, a, b),
        2 => v256Bin("vpunpcklwd", V, a, b),
        4 => v256Bin("vpunpckldq", V, a, b),
        8 => v256Bin("vpunpcklqdq", V, a, b),
        else => unreachable,
    };
}

inline fn vpunpckHi(comptime elem_bytes: usize, a: anytype, b: @TypeOf(a)) @TypeOf(a) {
    const V = @TypeOf(a);
    return switch (elem_bytes) {
        1 => v256Bin("vpunpckhbw", V, a, b),
        2 => v256Bin("vpunpckhwd", V, a, b),
        4 => v256Bin("vpunpckhdq", V, a, b),
        8 => v256Bin("vpunpckhqdq", V, a, b),
        else => unreachable,
    };
}

// ============================================================================
// 2-channel 256-bit AVX2 Load & Store (64 bytes)
// ============================================================================

inline fn load2_256(comptime T: type, src: [*]const u8) [2]@Vector(32 / @sizeOf(T), T) {
    switch (@sizeOf(T)) {
        1 => {
            const mask: Words16 = @splat(0x00ff);
            const lo = loadPair128(Words16, src, 0, 32);
            const hi = loadPair128Last(Words16, src, 16, 48);
            return .{
                @bitCast(vpackuswb256(lo & mask, hi & mask)),
                @bitCast(vpackuswb256(lo >> @splat(8), hi >> @splat(8))),
            };
        },
        2 => {
            const mask: Dwords8 = @splat(0x0000_ffff);
            const lo = loadPair128(Dwords8, src, 0, 32);
            const hi = loadPair128Last(Dwords8, src, 16, 48);
            return .{
                @bitCast(vpackusdw256(lo & mask, hi & mask)),
                @bitCast(vpackusdw256(lo >> @splat(16), hi >> @splat(16))),
            };
        },
        4 => {
            const lo = loadPair128(Floats8, src, 0, 32);
            const hi = loadPair128Last(Floats8, src, 16, 48);
            return .{
                @bitCast(v256BinImm("vshufps", 0x88, Floats8, lo, hi)),
                @bitCast(v256BinImm("vshufps", 0xdd, Floats8, lo, hi)),
            };
        },
        8 => {
            const lo = loadPair128(Qwords4, src, 0, 32);
            const hi = loadPair128Last(Qwords4, src, 16, 48);
            return .{
                @bitCast(vpunpckLo(8, lo, hi)),
                @bitCast(vpunpckHi(8, lo, hi)),
            };
        },
        else => @compileError("unsupported element size"),
    }
}

inline fn store2_256(comptime T: type, dst: [*]u8, values: [2]@Vector(32 / @sizeOf(T), T)) void {
    const V = @Vector(32 / @sizeOf(T), T);
    if (T == f64) {
        // Allows LLVM to emit `vbroadcastf128 + vshufpd $0xc` (2 Port-5 uops total!)
        // when values originate from memory, and clean 4-insn unpack+perm from registers.
        const a: Doubles4 = values[0];
        const b: Doubles4 = values[1];
        store32(dst, 0, @shuffle(f64, a, b, [4]i32{ 0, ~@as(i32, 0), 1, ~@as(i32, 1) }));
        store32(dst, 32, @shuffle(f64, a, b, [4]i32{ 2, ~@as(i32, 2), 3, ~@as(i32, 3) }));
        return;
    }
    const t0 = vpunpckLo(@sizeOf(T), values[0], values[1]);
    const t1 = vpunpckHi(@sizeOf(T), values[0], values[1]);
    store32(dst, 0, combineLo128(V, t0, t1));
    store32(dst, 32, combineHi128(V, t0, t1));
}

// ============================================================================
// 3-channel 256-bit AVX2 Load & Store for 32-bit and 64-bit elements (96 bytes)
// ============================================================================

inline fn load3_256(comptime T: type, src: [*]const u8) [3]@Vector(32 / @sizeOf(T), T) {
    switch (@sizeOf(T)) {
        4 => {
            // gcd(3, 8) == 1: 6x vpblendd (p0/p1/p5) + 3x vpermd (only 3 Port-5 ops).
            const idx0: Dwords8 = .{ 0, 3, 6, 1, 4, 7, 2, 5 };
            const idx1: Dwords8 = .{ 1, 4, 7, 2, 5, 0, 3, 6 };
            const idx2: Dwords8 = .{ 2, 5, 0, 3, 6, 1, 4, 7 };
            const r0: Dwords8 = @as(*align(1) const Dwords8, @ptrCast(src + 0)).*;
            const r1: Dwords8 = @as(*align(1) const Dwords8, @ptrCast(src + 32)).*;
            const r2: Dwords8 = @as(*align(1) const Dwords8, @ptrCast(src + 64)).*;
            const raw0 = v256BinImm("vpblendd", 0x24, Dwords8, v256BinImm("vpblendd", 0x92, Dwords8, r0, r1), r2);
            const raw1 = v256BinImm("vpblendd", 0x24, Dwords8, v256BinImm("vpblendd", 0x92, Dwords8, r2, r0), r1);
            const raw2 = v256BinImm("vpblendd", 0x24, Dwords8, v256BinImm("vpblendd", 0x92, Dwords8, r1, r2), r0);
            return .{
                @bitCast(vpermd256(raw0, idx0)),
                @bitCast(vpermd256(raw1, idx1)),
                @bitCast(vpermd256(raw2, idx2)),
            };
        },
        8 => {
            // Lane-paired loads eliminate vperm2f128/vpermq: 2x vpblendd + 1x vpalignr (1 Port-5 uop!).
            const a = loadPair128(Qwords4, src, 0, 48); // [a0, b0 | a2, b2]
            const b = loadPair128(Qwords4, src, 16, 64); // [c0, a1 | c2, a3]
            const c = loadPair128Last(Qwords4, src, 32, 80); // [b1, c1 | b3, c3]
            const c0 = v256BinImm("vpblendd", 0xcc, Qwords4, a, b);
            const c1 = asm ("vpalignr $8, %[lo], %[hi], %[r]"
                : [r] "=x" (-> Qwords4),
                : [lo] "x" (a),
                  [hi] "x" (c),
            );
            const c2 = v256BinImm("vpblendd", 0xcc, Qwords4, b, c);
            return .{ @bitCast(c0), @bitCast(c1), @bitCast(c2) };
        },
        else => @compileError("load3_256 handles 32-bit and 64-bit elements"),
    }
}

inline fn store3_256(comptime T: type, dst: [*]u8, values: [3]@Vector(32 / @sizeOf(T), T)) void {
    switch (@sizeOf(T)) {
        4 => {
            const idx0: Dwords8 = .{ 0, 3, 6, 1, 4, 7, 2, 5 };
            const idx1: Dwords8 = .{ 5, 0, 3, 6, 1, 4, 7, 2 };
            const idx2: Dwords8 = .{ 2, 5, 0, 3, 6, 1, 4, 7 };
            const p0 = vpermd256(@bitCast(values[0]), idx0);
            const p1 = vpermd256(@bitCast(values[1]), idx1);
            const p2 = vpermd256(@bitCast(values[2]), idx2);
            store32(dst, 0, v256BinImm("vpblendd", 0x24, Dwords8, v256BinImm("vpblendd", 0x92, Dwords8, p0, p1), p2));
            store32(dst, 32, v256BinImm("vpblendd", 0x24, Dwords8, v256BinImm("vpblendd", 0x92, Dwords8, p2, p0), p1));
            store32(dst, 64, v256BinImm("vpblendd", 0x24, Dwords8, v256BinImm("vpblendd", 0x92, Dwords8, p1, p2), p0));
        },
        8 => {
            // Contiguous 32B stores in strictly increasing address order [0], [32], [64].
            const v0: Qwords4 = @bitCast(values[0]);
            const v1: Qwords4 = @bitCast(values[1]);
            const v2: Qwords4 = @bitCast(values[2]);
            const a = vpunpckLo(8, v0, v1); // [a0, b0 | a2, b2]
            const b = v256BinImm("vpblendd", 0xcc, Qwords4, v2, v0); // [c0, a1 | c2, a3]
            const c = vpunpckHi(8, v1, v2); // [b1, c1 | b3, c3]
            store32(dst, 0, combineLo128(Qwords4, a, b));
            store32(dst, 32, v256BinImm("vpblendd", 0xf0, Qwords4, c, a));
            store32(dst, 64, combineHi128(Qwords4, b, c));
        },
        else => @compileError("store3_256 handles 32-bit and 64-bit elements"),
    }
}

// ============================================================================
// 4-channel 256-bit AVX2 Load & Store (128 bytes)
// ============================================================================

inline fn transpose4x4InLaneDwords(a: Dwords8, b: Dwords8, c: Dwords8, d: Dwords8) [4]Dwords8 {
    const t0 = vpunpckLo(4, a, b);
    const t1 = vpunpckHi(4, a, b);
    const t2 = vpunpckLo(4, c, d);
    const t3 = vpunpckHi(4, c, d);
    return .{
        vpunpckLo(8, t0, t2),
        vpunpckHi(8, t0, t2),
        vpunpckLo(8, t1, t3),
        vpunpckHi(8, t1, t3),
    };
}

inline fn load4_256(comptime T: type, src: [*]const u8) [4]@Vector(32 / @sizeOf(T), T) {
    switch (@sizeOf(T)) {
        1 => {
            const lane_mask = [16]u8{ 0, 4, 8, 12, 1, 5, 9, 13, 2, 6, 10, 14, 3, 7, 11, 15 };
            const mask: Bytes32 = lane_mask ++ lane_mask;
            const a = vpshufb256(loadPair128(Bytes32, src, 0, 64), mask);
            const b = vpshufb256(loadPair128(Bytes32, src, 16, 80), mask);
            const c = vpshufb256(loadPair128(Bytes32, src, 32, 96), mask);
            const d = vpshufb256(loadPair128Last(Bytes32, src, 48, 112), mask);
            const t0 = vpunpckLo(4, a, b);
            const t1 = vpunpckLo(4, c, d);
            const t2 = vpunpckHi(4, a, b);
            const t3 = vpunpckHi(4, c, d);
            return .{
                @bitCast(vpunpckLo(8, t0, t1)),
                @bitCast(vpunpckHi(8, t0, t1)),
                @bitCast(vpunpckLo(8, t2, t3)),
                @bitCast(vpunpckHi(8, t2, t3)),
            };
        },
        2 => {
            const a = loadPair128(Words16, src, 0, 64);
            const b = loadPair128(Words16, src, 16, 80);
            const c = loadPair128(Words16, src, 32, 96);
            const d = loadPair128Last(Words16, src, 48, 112);
            const t0 = vpunpckLo(2, a, c);
            const t1 = vpunpckHi(2, a, c);
            const t2 = vpunpckLo(2, b, d);
            const t3 = vpunpckHi(2, b, d);
            const m0 = vpunpckLo(2, t0, t1);
            const m1 = vpunpckHi(2, t0, t1);
            const m2 = vpunpckLo(2, t2, t3);
            const m3 = vpunpckHi(2, t2, t3);
            return .{
                @bitCast(vpunpckLo(4, m0, m2)),
                @bitCast(vpunpckHi(4, m0, m2)),
                @bitCast(vpunpckLo(4, m1, m3)),
                @bitCast(vpunpckHi(4, m1, m3)),
            };
        },
        4 => {
            const a = loadPair128(Dwords8, src, 0, 64);
            const b = loadPair128(Dwords8, src, 16, 80);
            const c = loadPair128(Dwords8, src, 32, 96);
            const d = loadPair128Last(Dwords8, src, 48, 112);
            return @bitCast(transpose4x4InLaneDwords(a, b, c, d));
        },
        8 => {
            const a = loadPair128(Qwords4, src, 0, 64);
            const b = loadPair128(Qwords4, src, 16, 80);
            const c = loadPair128(Qwords4, src, 32, 96);
            const d = loadPair128Last(Qwords4, src, 48, 112);
            return .{
                @bitCast(vpunpckLo(8, a, c)),
                @bitCast(vpunpckHi(8, a, c)),
                @bitCast(vpunpckLo(8, b, d)),
                @bitCast(vpunpckHi(8, b, d)),
            };
        },
        else => @compileError("unsupported element size"),
    }
}

inline fn store4_256(comptime T: type, dst: [*]u8, values: [4]@Vector(32 / @sizeOf(T), T)) void {
    const V = @Vector(32 / @sizeOf(T), T);
    if (@sizeOf(T) == 8) {
        const v0: Qwords4 = @bitCast(values[0]);
        const v1: Qwords4 = @bitCast(values[1]);
        const v2: Qwords4 = @bitCast(values[2]);
        const v3: Qwords4 = @bitCast(values[3]);
        const q0 = vpunpckLo(8, v0, v1);
        const q1 = vpunpckLo(8, v2, v3);
        const q2 = vpunpckHi(8, v0, v1);
        const q3 = vpunpckHi(8, v2, v3);
        store32(dst, 0, combineLo128(Qwords4, q0, q1));
        store32(dst, 32, combineLo128(Qwords4, q2, q3));
        store32(dst, 64, combineHi128(Qwords4, q0, q1));
        store32(dst, 96, combineHi128(Qwords4, q2, q3));
        return;
    }
    const elem_bytes = @sizeOf(T);
    const p01_lo = vpunpckLo(elem_bytes, values[0], values[1]);
    const p01_hi = vpunpckHi(elem_bytes, values[0], values[1]);
    const p23_lo = vpunpckLo(elem_bytes, values[2], values[3]);
    const p23_hi = vpunpckHi(elem_bytes, values[2], values[3]);
    const q0 = vpunpckLo(elem_bytes * 2, p01_lo, p23_lo);
    const q1 = vpunpckHi(elem_bytes * 2, p01_lo, p23_lo);
    const q2 = vpunpckLo(elem_bytes * 2, p01_hi, p23_hi);
    const q3 = vpunpckHi(elem_bytes * 2, p01_hi, p23_hi);
    store32(dst, 0, combineLo128(V, q0, q1));
    store32(dst, 32, combineLo128(V, q2, q3));
    store32(dst, 64, combineHi128(V, q0, q1));
    store32(dst, 96, combineHi128(V, q2, q3));
}

// ============================================================================
// 8-channel 256-bit AVX2 Load & Store (256 bytes)
// ============================================================================

inline fn transpose8x8InLaneWords(a: [8]Bytes32) [8]Bytes32 {
    var t: [8]Bytes32 = undefined;
    inline for (0..4) |k| {
        t[k * 2] = vpunpckLo(2, a[k * 2], a[k * 2 + 1]);
        t[k * 2 + 1] = vpunpckHi(2, a[k * 2], a[k * 2 + 1]);
    }
    const m0 = vpunpckLo(4, t[0], t[2]);
    const m1 = vpunpckHi(4, t[0], t[2]);
    const m2 = vpunpckLo(4, t[4], t[6]);
    const m3 = vpunpckHi(4, t[4], t[6]);
    const m4 = vpunpckLo(4, t[1], t[3]);
    const m5 = vpunpckHi(4, t[1], t[3]);
    const m6 = vpunpckLo(4, t[5], t[7]);
    const m7 = vpunpckHi(4, t[5], t[7]);
    return .{
        vpunpckLo(8, m0, m2),
        vpunpckHi(8, m0, m2),
        vpunpckLo(8, m1, m3),
        vpunpckHi(8, m1, m3),
        vpunpckLo(8, m4, m6),
        vpunpckHi(8, m4, m6),
        vpunpckLo(8, m5, m7),
        vpunpckHi(8, m5, m7),
    };
}

inline fn load8_256(comptime T: type, src: [*]const u8) [8]@Vector(32 / @sizeOf(T), T) {
    switch (@sizeOf(T)) {
        1 => {
            var a: [8]Bytes32 = undefined;
            inline for (0..7) |k| a[k] = loadPair128(Bytes32, src, k * 16, k * 16 + 128);
            a[7] = loadPair128Last(Bytes32, src, 112, 240);
            var t: [8]Bytes32 = undefined;
            inline for (0..4) |k| {
                t[k * 2] = vpunpckLo(1, a[k * 2], a[k * 2 + 1]);
                t[k * 2 + 1] = vpunpckHi(1, a[k * 2], a[k * 2 + 1]);
            }
            var u: [8]Bytes32 = undefined;
            inline for (0..4) |k| {
                u[k * 2] = vpunpckLo(1, t[k * 2], t[k * 2 + 1]);
                u[k * 2 + 1] = vpunpckHi(1, t[k * 2], t[k * 2 + 1]);
            }
            const v0 = vpunpckLo(4, u[0], u[2]);
            const v1 = vpunpckHi(4, u[0], u[2]);
            const v2 = vpunpckLo(4, u[4], u[6]);
            const v3 = vpunpckHi(4, u[4], u[6]);
            const v4 = vpunpckLo(4, u[1], u[3]);
            const v5 = vpunpckHi(4, u[1], u[3]);
            const v6 = vpunpckLo(4, u[5], u[7]);
            const v7 = vpunpckHi(4, u[5], u[7]);
            return .{
                @bitCast(vpunpckLo(8, v0, v2)),
                @bitCast(vpunpckHi(8, v0, v2)),
                @bitCast(vpunpckLo(8, v1, v3)),
                @bitCast(vpunpckHi(8, v1, v3)),
                @bitCast(vpunpckLo(8, v4, v6)),
                @bitCast(vpunpckHi(8, v4, v6)),
                @bitCast(vpunpckLo(8, v5, v7)),
                @bitCast(vpunpckHi(8, v5, v7)),
            };
        },
        2 => {
            var a: [8]Bytes32 = undefined;
            inline for (0..7) |k| a[k] = loadPair128(Bytes32, src, k * 16, k * 16 + 128);
            a[7] = loadPair128Last(Bytes32, src, 112, 240);
            return @bitCast(transpose8x8InLaneWords(a));
        },
        4 => {
            const lo = transpose4x4InLaneDwords(
                loadPair128(Dwords8, src, 0, 128),
                loadPair128(Dwords8, src, 32, 160),
                loadPair128(Dwords8, src, 64, 192),
                loadPair128(Dwords8, src, 96, 224),
            );
            const hi = transpose4x4InLaneDwords(
                loadPair128(Dwords8, src, 16, 144),
                loadPair128(Dwords8, src, 48, 176),
                loadPair128(Dwords8, src, 80, 208),
                loadPair128Last(Dwords8, src, 112, 240),
            );
            return .{
                @bitCast(lo[0]), @bitCast(lo[1]), @bitCast(lo[2]), @bitCast(lo[3]),
                @bitCast(hi[0]), @bitCast(hi[1]), @bitCast(hi[2]), @bitCast(hi[3]),
            };
        },
        8 => {
            var out: [8]@Vector(4, T) = undefined;
            inline for (0..4) |g| {
                const p0 = loadPair128(Qwords4, src, g * 16, g * 16 + 128);
                const p1 = if (g == 3)
                    loadPair128Last(Qwords4, src, g * 16 + 64, g * 16 + 192)
                else
                    loadPair128(Qwords4, src, g * 16 + 64, g * 16 + 192);
                out[g * 2] = @bitCast(vpunpckLo(8, p0, p1));
                out[g * 2 + 1] = @bitCast(vpunpckHi(8, p0, p1));
            }
            return out;
        },
        else => @compileError("unsupported element size"),
    }
}

inline fn store8_256(comptime T: type, dst: [*]u8, values: [8]@Vector(32 / @sizeOf(T), T)) void {
    switch (@sizeOf(T)) {
        1 => {
            var p: [8]Bytes32 = undefined;
            inline for (0..4) |k| {
                const a: Bytes32 = @bitCast(values[k * 2]);
                const b: Bytes32 = @bitCast(values[k * 2 + 1]);
                p[k * 2] = vpunpckLo(1, a, b);
                p[k * 2 + 1] = vpunpckHi(1, a, b);
            }
            const q0 = vpunpckLo(2, p[0], p[2]);
            const q1 = vpunpckHi(2, p[0], p[2]);
            const q2 = vpunpckLo(2, p[1], p[3]);
            const q3 = vpunpckHi(2, p[1], p[3]);
            const q4 = vpunpckLo(2, p[4], p[6]);
            const q5 = vpunpckHi(2, p[4], p[6]);
            const q6 = vpunpckLo(2, p[5], p[7]);
            const q7 = vpunpckHi(2, p[5], p[7]);
            const f0 = vpunpckLo(4, q0, q4);
            const f1 = vpunpckHi(4, q0, q4);
            const f2 = vpunpckLo(4, q1, q5);
            const f3 = vpunpckHi(4, q1, q5);
            const f4 = vpunpckLo(4, q2, q6);
            const f5 = vpunpckHi(4, q2, q6);
            const f6 = vpunpckLo(4, q3, q7);
            const f7 = vpunpckHi(4, q3, q7);
            store32(dst, 0, combineLo128(Bytes32, f0, f1));
            store32(dst, 32, combineLo128(Bytes32, f2, f3));
            store32(dst, 64, combineLo128(Bytes32, f4, f5));
            store32(dst, 96, combineLo128(Bytes32, f6, f7));
            store32(dst, 128, combineHi128(Bytes32, f0, f1));
            store32(dst, 160, combineHi128(Bytes32, f2, f3));
            store32(dst, 192, combineHi128(Bytes32, f4, f5));
            store32(dst, 224, combineHi128(Bytes32, f6, f7));
        },
        2 => {
            const f = transpose8x8InLaneWords(@bitCast(values));
            store32(dst, 0, combineLo128(Bytes32, f[0], f[1]));
            store32(dst, 32, combineLo128(Bytes32, f[2], f[3]));
            store32(dst, 64, combineLo128(Bytes32, f[4], f[5]));
            store32(dst, 96, combineLo128(Bytes32, f[6], f[7]));
            store32(dst, 128, combineHi128(Bytes32, f[0], f[1]));
            store32(dst, 160, combineHi128(Bytes32, f[2], f[3]));
            store32(dst, 192, combineHi128(Bytes32, f[4], f[5]));
            store32(dst, 224, combineHi128(Bytes32, f[6], f[7]));
        },
        4 => {
            const lo = transpose4x4InLaneDwords(
                @bitCast(values[0]),
                @bitCast(values[1]),
                @bitCast(values[2]),
                @bitCast(values[3]),
            );
            const hi = transpose4x4InLaneDwords(
                @bitCast(values[4]),
                @bitCast(values[5]),
                @bitCast(values[6]),
                @bitCast(values[7]),
            );
            inline for (0..4) |k| store32(dst, k * 32, combineLo128(Dwords8, lo[k], hi[k]));
            inline for (0..4) |k| store32(dst, (k + 4) * 32, combineHi128(Dwords8, lo[k], hi[k]));
        },
        8 => {
            const v0: Qwords4 = @bitCast(values[0]);
            const v1: Qwords4 = @bitCast(values[1]);
            const v2: Qwords4 = @bitCast(values[2]);
            const v3: Qwords4 = @bitCast(values[3]);
            const v4: Qwords4 = @bitCast(values[4]);
            const v5: Qwords4 = @bitCast(values[5]);
            const v6: Qwords4 = @bitCast(values[6]);
            const v7: Qwords4 = @bitCast(values[7]);
            const a0 = vpunpckLo(8, v0, v1);
            const a1 = vpunpckLo(8, v2, v3);
            const b0 = vpunpckLo(8, v4, v5);
            const b1 = vpunpckLo(8, v6, v7);
            const c0 = vpunpckHi(8, v0, v1);
            const c1 = vpunpckHi(8, v2, v3);
            const d0 = vpunpckHi(8, v4, v5);
            const d1 = vpunpckHi(8, v6, v7);
            store32(dst, 0, combineLo128(Qwords4, a0, a1));
            store32(dst, 32, combineLo128(Qwords4, b0, b1));
            store32(dst, 64, combineLo128(Qwords4, c0, c1));
            store32(dst, 96, combineLo128(Qwords4, d0, d1));
            store32(dst, 128, combineHi128(Qwords4, a0, a1));
            store32(dst, 160, combineHi128(Qwords4, b0, b1));
            store32(dst, 192, combineHi128(Qwords4, c0, c1));
            store32(dst, 224, combineHi128(Qwords4, d0, d1));
        },
        else => @compileError("unsupported element size"),
    }
}

pub inline fn load256(comptime T: type, comptime channels: usize, src: [*]const u8) [channels]@Vector(32 / @sizeOf(T), T) {
    return switch (channels) {
        2 => load2_256(T, src),
        3 => load3_256(T, src),
        4 => load4_256(T, src),
        8 => load8_256(T, src),
        else => @compileError("unsupported channel count"),
    };
}

pub inline fn store256(comptime T: type, comptime channels: usize, dst: [*]u8, values: [channels]@Vector(32 / @sizeOf(T), T)) void {
    switch (channels) {
        2 => store2_256(T, dst, values),
        3 => store3_256(T, dst, values),
        4 => store4_256(T, dst, values),
        8 => store8_256(T, dst, values),
        else => @compileError("unsupported channel count"),
    }
}
