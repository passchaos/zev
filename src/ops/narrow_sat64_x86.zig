//! 64-bit integer saturating narrowing helpers for x86 SSE2 / SSE4.1 / AVX2.
const nx = @import("numeric_x86.zig");
const ns = @import("narrow_sat_x86.zig");

const has_sse41 = nx.has_sse41;

const I8x16 = @Vector(16, i8);
const U8x16 = @Vector(16, u8);
const I32x4 = @Vector(4, i32);
const U32x4 = @Vector(4, u32);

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

inline fn keepI32x4(v: I32x4) I32x4 {
    return asm (""
        : [out] "=x" (-> I32x4),
        : [in] "0" (v),
    );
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
    if (comptime has_sse41) return u64DeintToI32x4(lo32, hi32);
    return ns.u32ClampForPack4Sse2(u64DeintToU32x4(lo32, hi32));
}

inline fn i64DeintToU32x4(lo32: I32x4, hi32: I32x4) U32x4 {
    const sign_hi = hi32 >> @splat(31);
    const pos_hi = @select(i32, hi32 > @as(I32x4, @splat(0)), @as(I32x4, @splat(-1)), @as(I32x4, @splat(0)));
    return @bitCast((lo32 & ~sign_hi) | pos_hi);
}

inline fn i64DeintToI32x4(lo32: I32x4, hi32: I32x4) I32x4 {
    const sign_lo = lo32 >> @splat(31);
    const sign_hi = keepI32x4(hi32 >> @splat(31));
    const sat_val = sign_hi ^ @as(I32x4, @splat(0x7fff_ffff));
    return @select(i32, hi32 == sign_lo, lo32, sat_val);
}

inline fn i64DeintToPackI32x4(comptime U: type, lo32: I32x4, hi32: I32x4) I32x4 {
    if (comptime !has_sse41 and (U == u16 or U == u8)) {
        return ns.u32ClampForPack4Sse2(i64DeintToU32x4(lo32, hi32));
    }
    return i64DeintToI32x4(lo32, hi32);
}

inline fn narrow64Chunk4(comptime T: type, comptime U: type, v: @Vector(4, T)) @Vector(4, U) {
    const d = deinterleave64x4(T, v);
    if (T == u64) {
        if (U == u32) return u64DeintToU32x4(d.lo, d.hi);
        if (U == i32) return u64DeintToI32x4(d.lo, d.hi);
        const c = u64DeintToPackI32x4(d.lo, d.hi);
        return ns.packU32ClampedPair(U, 4, c, c);
    }
    if (U == u32) return i64DeintToU32x4(d.lo, d.hi);
    if (U == i32) return i64DeintToI32x4(d.lo, d.hi);
    const c = i64DeintToPackI32x4(U, d.lo, d.hi);
    return ns.packU32ClampedPair(U, 4, c, c);
}

inline fn narrow64Pair8(comptime T: type, comptime U: type, a: @Vector(4, T), b: @Vector(4, T)) @Vector(8, U) {
    if (U == u32 or U == i32) {
        return @shuffle(U, narrow64Chunk4(T, U, a), narrow64Chunk4(T, U, b), [8]i32{ 0, 1, 2, 3, ~@as(i32, 0), ~@as(i32, 1), ~@as(i32, 2), ~@as(i32, 3) });
    }
    const da = deinterleave64x4(T, a);
    const db = deinterleave64x4(T, b);
    if (T == u64) {
        return ns.packU32ClampedPair(U, 8, u64DeintToPackI32x4(da.lo, da.hi), u64DeintToPackI32x4(db.lo, db.hi));
    }
    return ns.packU32ClampedPair(U, 8, i64DeintToPackI32x4(U, da.lo, da.hi), i64DeintToPackI32x4(U, db.lo, db.hi));
}

pub inline fn narrowSat64(comptime T: type, comptime U: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, U) {
    if (N == 2) {
        const d = deinterleave64x2(T, value);
        if (T == u64) {
            if (U == u32) return @shuffle(u32, u64DeintToU32x4(d.lo, d.hi), undefined, [2]i32{ 0, 1 });
            if (U == i32) return @shuffle(i32, u64DeintToI32x4(d.lo, d.hi), undefined, [2]i32{ 0, 1 });
            const c = u64DeintToPackI32x4(d.lo, d.hi);
            return ns.packU32ClampedPair(U, 2, c, c);
        }
        if (U == u32) return @shuffle(u32, i64DeintToU32x4(d.lo, d.hi), undefined, [2]i32{ 0, 1 });
        if (U == i32) return @shuffle(i32, i64DeintToI32x4(d.lo, d.hi), undefined, [2]i32{ 0, 1 });
        const c = i64DeintToPackI32x4(U, d.lo, d.hi);
        return ns.packU32ClampedPair(U, 2, c, c);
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
            const w0 = ns.packssdw128(c0, c1);
            const w1 = ns.packssdw128(c2, c3);
            out[i] = if (U == i8) ns.packsswb128(w0, w1) else @as(@Vector(16, U), ns.packuswb128(w0, w1));
        }
        return @bitCast(out);
    }
    const pairs: [N / 8][2]@Vector(4, T) = @bitCast(value);
    var out: [N / 8]@Vector(8, U) = undefined;
    inline for (0..N / 8) |i| out[i] = narrow64Pair8(T, U, pairs[i][0], pairs[i][1]);
    return @bitCast(out);
}
