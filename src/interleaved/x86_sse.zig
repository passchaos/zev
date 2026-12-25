const std = @import("std");
const builtin = @import("builtin");

const has_ssse3 = builtin.cpu.arch == .x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3);
const has_sse4_1 = builtin.cpu.arch == .x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_1);
const has_avx = builtin.cpu.arch == .x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx);

const Bytes16 = @Vector(16, u8);
const Words8 = @Vector(8, u16);
const Dwords4 = @Vector(4, u32);
const Floats4 = @Vector(4, f32);
const Doubles2 = @Vector(2, f64);

// ============================================================================
// 128-bit SSE2 / SSSE3 / SSE4.1 / AVX primitives (VEX when AVX is enabled,
// legacy 2-operand SSE when AVX is absent -> zero AVX/SSE transition penalty).
// ============================================================================

inline fn v128Bin(comptime sse_op: []const u8, comptime V: type, a: V, b: V) V {
    if (comptime has_avx) {
        return asm ("v" ++ sse_op ++ " %[b], %[a], %[r]"
            : [r] "=x" (-> V),
            : [a] "x" (a),
              [b] "x" (b),
        );
    }
    var r = a;
    asm (sse_op ++ " %[b], %[r]"
        : [r] "+x" (r),
        : [b] "x" (b),
    );
    return r;
}

inline fn v128BinImm(comptime sse_op: []const u8, comptime imm: u8, comptime V: type, a: V, b: V) V {
    const imm_str = std.fmt.comptimePrint("0x{x}", .{imm});
    if (comptime has_avx) {
        return asm ("v" ++ sse_op ++ " $" ++ imm_str ++ ", %[b], %[a], %[r]"
            : [r] "=x" (-> V),
            : [a] "x" (a),
              [b] "x" (b),
        );
    }
    var r = a;
    asm (sse_op ++ " $" ++ imm_str ++ ", %[b], %[r]"
        : [r] "+x" (r),
        : [b] "x" (b),
    );
    return r;
}

inline fn v128UnImm(comptime sse_op: []const u8, comptime imm: u8, comptime V: type, a: V) V {
    const imm_str = std.fmt.comptimePrint("0x{x}", .{imm});
    if (comptime has_avx) {
        return asm ("v" ++ sse_op ++ " $" ++ imm_str ++ ", %[a], %[r]"
            : [r] "=x" (-> V),
            : [a] "x" (a),
        );
    }
    return asm (sse_op ++ " $" ++ imm_str ++ ", %[a], %[r]"
        : [r] "=x" (-> V),
        : [a] "x" (a),
    );
}

inline fn packuswb128(a: Words8, b: Words8) Bytes16 {
    if (comptime has_avx) {
        return asm ("vpackuswb %[b], %[a], %[r]"
            : [r] "=x" (-> Bytes16),
            : [a] "x" (a),
              [b] "x" (b),
        );
    }
    var r = a;
    asm ("packuswb %[b], %[r]"
        : [r] "+x" (r),
        : [b] "x" (b),
    );
    return @bitCast(r);
}

inline fn packusdw128(a: Dwords4, b: Dwords4) Words8 {
    if (comptime has_avx) {
        return asm ("vpackusdw %[b], %[a], %[r]"
            : [r] "=x" (-> Words8),
            : [a] "x" (a),
              [b] "x" (b),
        );
    }
    var r = a;
    asm ("packusdw %[b], %[r]"
        : [r] "+x" (r),
        : [b] "x" (b),
    );
    return @bitCast(r);
}

inline fn packssdw128(a: @Vector(4, i32), b: @Vector(4, i32)) Words8 {
    if (comptime has_avx) {
        return asm ("vpackssdw %[b], %[a], %[r]"
            : [r] "=x" (-> Words8),
            : [a] "x" (a),
              [b] "x" (b),
        );
    }
    var r = a;
    asm ("packssdw %[b], %[r]"
        : [r] "+x" (r),
        : [b] "x" (b),
    );
    return @bitCast(r);
}

inline fn vunpackLo128(comptime elem_bytes: usize, a: anytype, b: @TypeOf(a)) @TypeOf(a) {
    const V = @TypeOf(a);
    return switch (elem_bytes) {
        1 => v128Bin("punpcklbw", V, a, b),
        2 => v128Bin("punpcklwd", V, a, b),
        4 => v128Bin("punpckldq", V, a, b),
        8 => v128Bin("punpcklqdq", V, a, b),
        else => unreachable,
    };
}

inline fn vunpackHi128(comptime elem_bytes: usize, a: anytype, b: @TypeOf(a)) @TypeOf(a) {
    const V = @TypeOf(a);
    return switch (elem_bytes) {
        1 => v128Bin("punpckhbw", V, a, b),
        2 => v128Bin("punpckhwd", V, a, b),
        4 => v128Bin("punpckhdq", V, a, b),
        8 => v128Bin("punpckhqdq", V, a, b),
        else => unreachable,
    };
}

// ============================================================================
// 128-bit Unpack & Pack (channels 2, 3[32/64-bit], 4, 8)
// ============================================================================

inline fn unpack2_128(comptime T: type, rows: [2]@Vector(16 / @sizeOf(T), T)) [2]@Vector(16 / @sizeOf(T), T) {
    switch (@sizeOf(T)) {
        1 => {
            const mask: Words8 = @splat(0x00ff);
            const r0: Words8 = @bitCast(rows[0]);
            const r1: Words8 = @bitCast(rows[1]);
            return .{
                @bitCast(packuswb128(r0 & mask, r1 & mask)),
                @bitCast(packuswb128(r0 >> @splat(8), r1 >> @splat(8))),
            };
        },
        2 => {
            if (comptime has_sse4_1) {
                const mask: Dwords4 = @splat(0x0000_ffff);
                const r0: Dwords4 = @bitCast(rows[0]);
                const r1: Dwords4 = @bitCast(rows[1]);
                return .{
                    @bitCast(packusdw128(r0 & mask, r1 & mask)),
                    @bitCast(packusdw128(r0 >> @splat(16), r1 >> @splat(16))),
                };
            }
            const I4 = @Vector(4, i32);
            const r0: I4 = @bitCast(rows[0]);
            const r1: I4 = @bitCast(rows[1]);
            return .{
                @bitCast(packssdw128((r0 << @splat(16)) >> @splat(16), (r1 << @splat(16)) >> @splat(16))),
                @bitCast(packssdw128(r0 >> @splat(16), r1 >> @splat(16))),
            };
        },
        4 => {
            const r0: Floats4 = @bitCast(rows[0]);
            const r1: Floats4 = @bitCast(rows[1]);
            return .{
                @bitCast(v128BinImm("shufps", 0x88, Floats4, r0, r1)),
                @bitCast(v128BinImm("shufps", 0xdd, Floats4, r0, r1)),
            };
        },
        8 => return .{
            vunpackLo128(8, rows[0], rows[1]),
            vunpackHi128(8, rows[0], rows[1]),
        },
        else => @compileError("unsupported element size"),
    }
}

inline fn pack2_128(comptime T: type, values: [2]@Vector(16 / @sizeOf(T), T)) [2]@Vector(16 / @sizeOf(T), T) {
    return .{
        vunpackLo128(@sizeOf(T), values[0], values[1]),
        vunpackHi128(@sizeOf(T), values[0], values[1]),
    };
}

inline fn unpack3_128(comptime T: type, rows: [3]@Vector(16 / @sizeOf(T), T)) [3]@Vector(16 / @sizeOf(T), T) {
    switch (@sizeOf(T)) {
        4 => {
            if (comptime has_sse4_1) {
                const r0: Dwords4 = @bitCast(rows[0]);
                const r1: Dwords4 = @bitCast(rows[1]);
                const r2: Dwords4 = @bitCast(rows[2]);
                const raw0 = v128BinImm("pblendw", 0x30, Dwords4, v128BinImm("pblendw", 0x0c, Dwords4, r0, r2), r1);
                const raw1 = v128BinImm("pblendw", 0x30, Dwords4, v128BinImm("pblendw", 0x0c, Dwords4, r1, r0), r2);
                const raw2 = v128BinImm("pblendw", 0x30, Dwords4, v128BinImm("pblendw", 0x0c, Dwords4, r2, r1), r0);
                return .{
                    @bitCast(v128UnImm("pshufd", 0x6c, Dwords4, raw0)),
                    @bitCast(v128UnImm("pshufd", 0xb1, Dwords4, raw1)),
                    @bitCast(v128UnImm("pshufd", 0xc6, Dwords4, raw2)),
                };
            }
            // Baseline SSE2: 7x shufps.
            const r0: Floats4 = @bitCast(rows[0]);
            const r1: Floats4 = @bitCast(rows[1]);
            const r2: Floats4 = @bitCast(rows[2]);
            const b0 = v128BinImm("shufps", 0x5a, Floats4, r1, r2);
            const c0 = v128BinImm("shufps", 0x8c, Floats4, r0, b0);
            const a1 = v128BinImm("shufps", 0x05, Floats4, r0, r1);
            const b1 = v128BinImm("shufps", 0xaf, Floats4, r1, r2);
            const c1 = v128BinImm("shufps", 0x88, Floats4, a1, b1);
            const a2 = v128BinImm("shufps", 0x5a, Floats4, r0, r1);
            const c2 = v128BinImm("shufps", 0xc8, Floats4, a2, r2);
            return .{ @bitCast(c0), @bitCast(c1), @bitCast(c2) };
        },
        8 => {
            const r0: Doubles2 = @bitCast(rows[0]);
            const r1: Doubles2 = @bitCast(rows[1]);
            const r2: Doubles2 = @bitCast(rows[2]);
            return .{
                @bitCast(v128BinImm("shufpd", 0x2, Doubles2, r0, r1)),
                @bitCast(v128BinImm("shufpd", 0x1, Doubles2, r0, r2)),
                @bitCast(v128BinImm("shufpd", 0x2, Doubles2, r1, r2)),
            };
        },
        else => @compileError("unpack3_128 handles 32-bit and 64-bit elements"),
    }
}

inline fn pack3_128(comptime T: type, values: [3]@Vector(16 / @sizeOf(T), T)) [3]@Vector(16 / @sizeOf(T), T) {
    switch (@sizeOf(T)) {
        4 => {
            if (comptime has_sse4_1) {
                const p0 = v128UnImm("pshufd", 0x6c, Dwords4, @bitCast(values[0]));
                const p1 = v128UnImm("pshufd", 0xb1, Dwords4, @bitCast(values[1]));
                const p2 = v128UnImm("pshufd", 0xc6, Dwords4, @bitCast(values[2]));
                return .{
                    @bitCast(v128BinImm("pblendw", 0x30, Dwords4, v128BinImm("pblendw", 0x0c, Dwords4, p0, p1), p2)),
                    @bitCast(v128BinImm("pblendw", 0x30, Dwords4, v128BinImm("pblendw", 0x0c, Dwords4, p1, p2), p0)),
                    @bitCast(v128BinImm("pblendw", 0x30, Dwords4, v128BinImm("pblendw", 0x0c, Dwords4, p2, p0), p1)),
                };
            }
            const c0: Floats4 = @bitCast(values[0]);
            const c1: Floats4 = @bitCast(values[1]);
            const c2: Floats4 = @bitCast(values[2]);
            const a = v128Bin("unpcklps", Floats4, c0, c1);
            const b = v128Bin("unpcklps", Floats4, c2, c0);
            const r0 = v128BinImm("shufps", 0xc4, Floats4, a, b);
            const c = v128Bin("unpcklps", Floats4, c1, c2);
            const d = v128Bin("unpckhps", Floats4, c0, c1);
            const r1 = v128BinImm("shufps", 0x4e, Floats4, c, d);
            const e = v128Bin("unpckhps", Floats4, c2, c0);
            const f = v128Bin("unpckhps", Floats4, c1, c2);
            const r2 = v128BinImm("shufps", 0xec, Floats4, e, f);
            return .{ @bitCast(r0), @bitCast(r1), @bitCast(r2) };
        },
        8 => {
            const c0: Doubles2 = @bitCast(values[0]);
            const c1: Doubles2 = @bitCast(values[1]);
            const c2: Doubles2 = @bitCast(values[2]);
            return .{
                @bitCast(v128Bin("unpcklpd", Doubles2, c0, c1)),
                @bitCast(v128BinImm("shufpd", 0x2, Doubles2, c2, c0)),
                @bitCast(v128Bin("unpckhpd", Doubles2, c1, c2)),
            };
        },
        else => @compileError("pack3_128 handles 32-bit and 64-bit elements"),
    }
}

inline fn unpack4_128(comptime T: type, rows: [4]@Vector(16 / @sizeOf(T), T)) [4]@Vector(16 / @sizeOf(T), T) {
    switch (@sizeOf(T)) {
        1 => {
            const r0: Bytes16 = @bitCast(rows[0]);
            const r1: Bytes16 = @bitCast(rows[1]);
            const r2: Bytes16 = @bitCast(rows[2]);
            const r3: Bytes16 = @bitCast(rows[3]);
            if (comptime has_ssse3) {
                const mask: Bytes16 = .{ 0, 4, 8, 12, 1, 5, 9, 13, 2, 6, 10, 14, 3, 7, 11, 15 };
                const a = v128Bin("pshufb", Bytes16, r0, mask);
                const b = v128Bin("pshufb", Bytes16, r1, mask);
                const c = v128Bin("pshufb", Bytes16, r2, mask);
                const d = v128Bin("pshufb", Bytes16, r3, mask);
                const t0 = vunpackLo128(4, a, b);
                const t1 = vunpackLo128(4, c, d);
                const t2 = vunpackHi128(4, a, b);
                const t3 = vunpackHi128(4, c, d);
                return .{
                    @bitCast(vunpackLo128(8, t0, t1)),
                    @bitCast(vunpackHi128(8, t0, t1)),
                    @bitCast(vunpackLo128(8, t2, t3)),
                    @bitCast(vunpackHi128(8, t2, t3)),
                };
            }
            const t0 = vunpackLo128(1, r0, r1);
            const t1 = vunpackLo128(1, r2, r3);
            const t2 = vunpackHi128(1, r0, r1);
            const t3 = vunpackHi128(1, r2, r3);
            const m0 = vunpackLo128(1, t0, t2);
            const m1 = vunpackLo128(1, t1, t3);
            const m2 = vunpackHi128(1, t0, t2);
            const m3 = vunpackHi128(1, t1, t3);
            const v0 = vunpackLo128(1, m0, m2);
            const v1 = vunpackLo128(1, m1, m3);
            const v2 = vunpackHi128(1, m0, m2);
            const v3 = vunpackHi128(1, m1, m3);
            return .{
                @bitCast(vunpackLo128(8, v0, v1)),
                @bitCast(vunpackHi128(8, v0, v1)),
                @bitCast(vunpackLo128(8, v2, v3)),
                @bitCast(vunpackHi128(8, v2, v3)),
            };
        },
        2 => {
            const r0: Words8 = @bitCast(rows[0]);
            const r1: Words8 = @bitCast(rows[1]);
            const r2: Words8 = @bitCast(rows[2]);
            const r3: Words8 = @bitCast(rows[3]);
            const t0 = vunpackLo128(2, r0, r1);
            const t1 = vunpackHi128(2, r0, r1);
            const t2 = vunpackLo128(2, r2, r3);
            const t3 = vunpackHi128(2, r2, r3);
            const m0 = vunpackLo128(2, t0, t1);
            const m1 = vunpackHi128(2, t0, t1);
            const m2 = vunpackLo128(2, t2, t3);
            const m3 = vunpackHi128(2, t2, t3);
            return .{
                @bitCast(vunpackLo128(8, m0, m2)),
                @bitCast(vunpackHi128(8, m0, m2)),
                @bitCast(vunpackLo128(8, m1, m3)),
                @bitCast(vunpackHi128(8, m1, m3)),
            };
        },
        4 => {
            const t0 = vunpackLo128(4, rows[0], rows[1]);
            const t1 = vunpackHi128(4, rows[0], rows[1]);
            const t2 = vunpackLo128(4, rows[2], rows[3]);
            const t3 = vunpackHi128(4, rows[2], rows[3]);
            return .{
                vunpackLo128(8, t0, t2),
                vunpackHi128(8, t0, t2),
                vunpackLo128(8, t1, t3),
                vunpackHi128(8, t1, t3),
            };
        },
        8 => return .{
            vunpackLo128(8, rows[0], rows[2]),
            vunpackHi128(8, rows[0], rows[2]),
            vunpackLo128(8, rows[1], rows[3]),
            vunpackHi128(8, rows[1], rows[3]),
        },
        else => @compileError("unsupported element size"),
    }
}

inline fn pack4_128(comptime T: type, values: [4]@Vector(16 / @sizeOf(T), T)) [4]@Vector(16 / @sizeOf(T), T) {
    if (@sizeOf(T) == 8) {
        return .{
            vunpackLo128(8, values[0], values[1]),
            vunpackLo128(8, values[2], values[3]),
            vunpackHi128(8, values[0], values[1]),
            vunpackHi128(8, values[2], values[3]),
        };
    }
    const elem_bytes = @sizeOf(T);
    const p01_lo = vunpackLo128(elem_bytes, values[0], values[1]);
    const p01_hi = vunpackHi128(elem_bytes, values[0], values[1]);
    const p23_lo = vunpackLo128(elem_bytes, values[2], values[3]);
    const p23_hi = vunpackHi128(elem_bytes, values[2], values[3]);
    return .{
        vunpackLo128(elem_bytes * 2, p01_lo, p23_lo),
        vunpackHi128(elem_bytes * 2, p01_lo, p23_lo),
        vunpackLo128(elem_bytes * 2, p01_hi, p23_hi),
        vunpackHi128(elem_bytes * 2, p01_hi, p23_hi),
    };
}

inline fn transpose8x8Words128(a: [8]Bytes16) [8]Bytes16 {
    var t: [8]Bytes16 = undefined;
    inline for (0..4) |k| {
        t[k * 2] = vunpackLo128(2, a[k * 2], a[k * 2 + 1]);
        t[k * 2 + 1] = vunpackHi128(2, a[k * 2], a[k * 2 + 1]);
    }
    const m0 = vunpackLo128(4, t[0], t[2]);
    const m1 = vunpackHi128(4, t[0], t[2]);
    const m2 = vunpackLo128(4, t[4], t[6]);
    const m3 = vunpackHi128(4, t[4], t[6]);
    const m4 = vunpackLo128(4, t[1], t[3]);
    const m5 = vunpackHi128(4, t[1], t[3]);
    const m6 = vunpackLo128(4, t[5], t[7]);
    const m7 = vunpackHi128(4, t[5], t[7]);
    return .{
        vunpackLo128(8, m0, m2),
        vunpackHi128(8, m0, m2),
        vunpackLo128(8, m1, m3),
        vunpackHi128(8, m1, m3),
        vunpackLo128(8, m4, m6),
        vunpackHi128(8, m4, m6),
        vunpackLo128(8, m5, m7),
        vunpackHi128(8, m5, m7),
    };
}

inline fn unpack8_128(comptime T: type, rows: [8]@Vector(16 / @sizeOf(T), T)) [8]@Vector(16 / @sizeOf(T), T) {
    switch (@sizeOf(T)) {
        1 => {
            var t: [8]Bytes16 = undefined;
            inline for (0..4) |k| {
                const a: Bytes16 = @bitCast(rows[k * 2]);
                const b: Bytes16 = @bitCast(rows[k * 2 + 1]);
                t[k * 2] = vunpackLo128(1, a, b);
                t[k * 2 + 1] = vunpackHi128(1, a, b);
            }
            var u: [8]Bytes16 = undefined;
            inline for (0..4) |k| {
                u[k * 2] = vunpackLo128(1, t[k * 2], t[k * 2 + 1]);
                u[k * 2 + 1] = vunpackHi128(1, t[k * 2], t[k * 2 + 1]);
            }
            const v0 = vunpackLo128(4, u[0], u[2]);
            const v1 = vunpackHi128(4, u[0], u[2]);
            const v2 = vunpackLo128(4, u[4], u[6]);
            const v3 = vunpackHi128(4, u[4], u[6]);
            const v4 = vunpackLo128(4, u[1], u[3]);
            const v5 = vunpackHi128(4, u[1], u[3]);
            const v6 = vunpackLo128(4, u[5], u[7]);
            const v7 = vunpackHi128(4, u[5], u[7]);
            return .{
                @bitCast(vunpackLo128(8, v0, v2)),
                @bitCast(vunpackHi128(8, v0, v2)),
                @bitCast(vunpackLo128(8, v1, v3)),
                @bitCast(vunpackHi128(8, v1, v3)),
                @bitCast(vunpackLo128(8, v4, v6)),
                @bitCast(vunpackHi128(8, v4, v6)),
                @bitCast(vunpackLo128(8, v5, v7)),
                @bitCast(vunpackHi128(8, v5, v7)),
            };
        },
        2 => return @bitCast(transpose8x8Words128(@bitCast(rows))),
        4 => {
            const lo = unpack4_128(T, .{ rows[0], rows[2], rows[4], rows[6] });
            const hi = unpack4_128(T, .{ rows[1], rows[3], rows[5], rows[7] });
            return .{ lo[0], lo[1], lo[2], lo[3], hi[0], hi[1], hi[2], hi[3] };
        },
        8 => return .{
            vunpackLo128(8, rows[0], rows[4]),
            vunpackHi128(8, rows[0], rows[4]),
            vunpackLo128(8, rows[1], rows[5]),
            vunpackHi128(8, rows[1], rows[5]),
            vunpackLo128(8, rows[2], rows[6]),
            vunpackHi128(8, rows[2], rows[6]),
            vunpackLo128(8, rows[3], rows[7]),
            vunpackHi128(8, rows[3], rows[7]),
        },
        else => @compileError("unsupported element size"),
    }
}

inline fn pack8_128(comptime T: type, values: [8]@Vector(16 / @sizeOf(T), T)) [8]@Vector(16 / @sizeOf(T), T) {
    switch (@sizeOf(T)) {
        1 => {
            var p: [8]Bytes16 = undefined;
            inline for (0..4) |k| {
                const a: Bytes16 = @bitCast(values[k * 2]);
                const b: Bytes16 = @bitCast(values[k * 2 + 1]);
                p[k * 2] = vunpackLo128(1, a, b);
                p[k * 2 + 1] = vunpackHi128(1, a, b);
            }
            const q0 = vunpackLo128(2, p[0], p[2]);
            const q1 = vunpackHi128(2, p[0], p[2]);
            const q2 = vunpackLo128(2, p[1], p[3]);
            const q3 = vunpackHi128(2, p[1], p[3]);
            const q4 = vunpackLo128(2, p[4], p[6]);
            const q5 = vunpackHi128(2, p[4], p[6]);
            const q6 = vunpackLo128(2, p[5], p[7]);
            const q7 = vunpackHi128(2, p[5], p[7]);
            return .{
                @bitCast(vunpackLo128(4, q0, q4)),
                @bitCast(vunpackHi128(4, q0, q4)),
                @bitCast(vunpackLo128(4, q1, q5)),
                @bitCast(vunpackHi128(4, q1, q5)),
                @bitCast(vunpackLo128(4, q2, q6)),
                @bitCast(vunpackHi128(4, q2, q6)),
                @bitCast(vunpackLo128(4, q3, q7)),
                @bitCast(vunpackHi128(4, q3, q7)),
            };
        },
        2 => return @bitCast(transpose8x8Words128(@bitCast(values))),
        4 => {
            const lo = pack4_128(T, .{ values[0], values[1], values[2], values[3] });
            const hi = pack4_128(T, .{ values[4], values[5], values[6], values[7] });
            return .{ lo[0], hi[0], lo[1], hi[1], lo[2], hi[2], lo[3], hi[3] };
        },
        8 => return .{
            vunpackLo128(8, values[0], values[1]),
            vunpackLo128(8, values[2], values[3]),
            vunpackLo128(8, values[4], values[5]),
            vunpackLo128(8, values[6], values[7]),
            vunpackHi128(8, values[0], values[1]),
            vunpackHi128(8, values[2], values[3]),
            vunpackHi128(8, values[4], values[5]),
            vunpackHi128(8, values[6], values[7]),
        },
        else => @compileError("unsupported element size"),
    }
}

pub inline fn unpack128(comptime T: type, comptime channels: usize, rows: [channels]@Vector(16 / @sizeOf(T), T)) [channels]@Vector(16 / @sizeOf(T), T) {
    return switch (channels) {
        2 => unpack2_128(T, rows),
        3 => unpack3_128(T, rows),
        4 => unpack4_128(T, rows),
        8 => unpack8_128(T, rows),
        else => @compileError("unsupported channel count"),
    };
}

pub inline fn pack128(comptime T: type, comptime channels: usize, values: [channels]@Vector(16 / @sizeOf(T), T)) [channels]@Vector(16 / @sizeOf(T), T) {
    return switch (channels) {
        2 => pack2_128(T, values),
        3 => pack3_128(T, values),
        4 => pack4_128(T, values),
        8 => pack8_128(T, values),
        else => @compileError("unsupported channel count"),
    };
}
