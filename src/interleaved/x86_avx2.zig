const std = @import("std");
const c8 = @import("x86_avx2_c8.zig");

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

pub inline fn loadPair128(comptime V: type, base: [*]const u8, comptime lo_off: usize, comptime hi_off: usize) V {
    const lo: Bytes16 = @as(*align(1) const Bytes16, @ptrCast(base + lo_off)).*;
    const hi: Bytes16 = @as(*align(1) const Bytes16, @ptrCast(base + hi_off)).*;
    return @bitCast(@shuffle(u8, lo, hi, pair_128_mask));
}

pub inline fn loadPair128Last(comptime V: type, base: [*]const u8, comptime lo_off: usize, comptime hi_off: usize) V {
    const lo: Bytes16 = @as(*align(1) const Bytes16, @ptrCast(base + lo_off)).*;
    const hi: Bytes16 = @as(*align(1) const Bytes16, @ptrCast(base + hi_off)).*;
    const wide_lo: Bytes32 = @shuffle(u8, lo, @as(Bytes16, undefined), pair_128_mask);
    return @bitCast(asm ("vinserti128 $1, %[hi], %[lo], %[r]"
        : [r] "=x" (-> Bytes32),
        : [lo] "x" (wide_lo),
          [hi] "x" (hi),
    ));
}

pub inline fn store32(base: [*]u8, comptime off: usize, val: anytype) void {
    @as(*align(1) @TypeOf(val), @ptrCast(base + off)).* = val;
}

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

pub inline fn combineLo128(comptime V: type, a: V, b: V) V {
    const b_lo: Bytes16 = @shuffle(u8, @as(Bytes32, @bitCast(b)), undefined, [16]i32{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 });
    return asm ("vinserti128 $1, %[b_lo], %[a], %[r]"
        : [r] "=x" (-> V),
        : [a] "x" (a),
          [b_lo] "x" (b_lo),
    );
}

pub inline fn combineHi128(comptime V: type, a: V, b: V) V {
    return v256BinImm("vperm2i128", 0x31, V, a, b);
}

inline fn joinLanes128(first: Bytes32, last: Bytes32, comptime first_lane: i32, comptime last_lane: i32) Bytes32 {
    const fw = first_lane * 2;
    const lw = last_lane * 2;
    return @bitCast(@shuffle(u64, @as(Qwords4, @bitCast(first)), @as(Qwords4, @bitCast(last)), [4]i32{ fw, fw + 1, ~lw, ~(lw + 1) }));
}

inline fn vpshufb256(data: Bytes32, mask: Bytes32) Bytes32 {
    return v256Bin("vpshufb", Bytes32, data, mask);
}

inline fn vpermd256(data: Dwords8, idx: Dwords8) Dwords8 {
    return asm ("vpermd %[data], %[idx], %[r]"
        : [r] "=x" (-> Dwords8),
        : [idx] "x" (idx),
          [data] "x" (data),
    );
}

inline fn vpackuswb256(a: Words16, b: Words16) Bytes32 {
    return v256Bin("vpackuswb", Bytes32, @bitCast(a), @bitCast(b));
}

inline fn vpackusdw256(a: Dwords8, b: Dwords8) Words16 {
    return v256Bin("vpackusdw", Words16, @bitCast(a), @bitCast(b));
}

pub inline fn vpunpckLo(comptime elem_bytes: usize, a: anytype, b: @TypeOf(a)) @TypeOf(a) {
    const V = @TypeOf(a);
    return switch (elem_bytes) {
        1 => v256Bin("vpunpcklbw", V, a, b),
        2 => v256Bin("vpunpcklwd", V, a, b),
        4 => v256Bin("vpunpckldq", V, a, b),
        8 => v256Bin("vpunpcklqdq", V, a, b),
        else => unreachable,
    };
}

pub inline fn vpunpckHi(comptime elem_bytes: usize, a: anytype, b: @TypeOf(a)) @TypeOf(a) {
    const V = @TypeOf(a);
    return switch (elem_bytes) {
        1 => v256Bin("vpunpckhbw", V, a, b),
        2 => v256Bin("vpunpckhwd", V, a, b),
        4 => v256Bin("vpunpckhdq", V, a, b),
        8 => v256Bin("vpunpckhqdq", V, a, b),
        else => unreachable,
    };
}

// 2-channel 256-bit AVX2 Load, Store, Pack & Unpack (64 bytes)

inline fn unpack2Pairs(comptime T: type, lo_bytes: Bytes32, hi_bytes: Bytes32) [2]@Vector(32 / @sizeOf(T), T) {
    switch (@sizeOf(T)) {
        1 => {
            const mask: Words16 = @splat(0x00ff);
            const lo: Words16 = @bitCast(lo_bytes);
            const hi: Words16 = @bitCast(hi_bytes);
            return .{
                @bitCast(vpackuswb256(lo & mask, hi & mask)),
                @bitCast(vpackuswb256(lo >> @splat(8), hi >> @splat(8))),
            };
        },
        2 => {
            const mask: Dwords8 = @splat(0x0000_ffff);
            const lo: Dwords8 = @bitCast(lo_bytes);
            const hi: Dwords8 = @bitCast(hi_bytes);
            return .{
                @bitCast(vpackusdw256(lo & mask, hi & mask)),
                @bitCast(vpackusdw256(lo >> @splat(16), hi >> @splat(16))),
            };
        },
        4 => {
            const lo: Floats8 = @bitCast(lo_bytes);
            const hi: Floats8 = @bitCast(hi_bytes);
            return .{
                @bitCast(v256BinImm("vshufps", 0x88, Floats8, lo, hi)),
                @bitCast(v256BinImm("vshufps", 0xdd, Floats8, lo, hi)),
            };
        },
        8 => {
            const lo: Qwords4 = @bitCast(lo_bytes);
            const hi: Qwords4 = @bitCast(hi_bytes);
            return .{ @bitCast(vpunpckLo(8, lo, hi)), @bitCast(vpunpckHi(8, lo, hi)) };
        },
        else => @compileError("unsupported element size"),
    }
}

inline fn load2_256(comptime T: type, src: [*]const u8) [2]@Vector(32 / @sizeOf(T), T) {
    return unpack2Pairs(T, loadPair128(Bytes32, src, 0, 32), loadPair128Last(Bytes32, src, 16, 48));
}

inline fn unpack2_256(comptime T: type, rows: [2]Bytes32) [2]@Vector(32 / @sizeOf(T), T) {
    return unpack2Pairs(T, combineLo128(Bytes32, rows[0], rows[1]), combineHi128(Bytes32, rows[0], rows[1]));
}

inline fn pack2_256(comptime T: type, values: [2]@Vector(32 / @sizeOf(T), T)) [2]Bytes32 {
    const V = @Vector(32 / @sizeOf(T), T);
    const t0 = vpunpckLo(@sizeOf(T), values[0], values[1]);
    const t1 = vpunpckHi(@sizeOf(T), values[0], values[1]);
    return .{ @bitCast(combineLo128(V, t0, t1)), @bitCast(combineHi128(V, t0, t1)) };
}

inline fn store2_256(comptime T: type, dst: [*]u8, values: [2]@Vector(32 / @sizeOf(T), T)) void {
    if (T == f64) {
        const a: Doubles4 = values[0];
        const b: Doubles4 = values[1];
        store32(dst, 0, @shuffle(f64, a, b, [4]i32{ 0, ~@as(i32, 0), 1, ~@as(i32, 1) }));
        store32(dst, 32, @shuffle(f64, a, b, [4]i32{ 2, ~@as(i32, 2), 3, ~@as(i32, 3) }));
        return;
    }
    const rows = pack2_256(T, values);
    inline for (rows, 0..) |row, k| store32(dst, k * 32, row);
}

// 3-channel 256-bit AVX2 Load, Store, Pack & Unpack for 32/64-bit (96 bytes)

inline fn unpack3Dwords(r0: Dwords8, r1: Dwords8, r2: Dwords8) [3]Dwords8 {
    const idx0: Dwords8 = .{ 0, 3, 6, 1, 4, 7, 2, 5 };
    const idx1: Dwords8 = .{ 1, 4, 7, 2, 5, 0, 3, 6 };
    const idx2: Dwords8 = .{ 2, 5, 0, 3, 6, 1, 4, 7 };
    const raw0 = v256BinImm("vpblendd", 0x24, Dwords8, v256BinImm("vpblendd", 0x92, Dwords8, r0, r1), r2);
    const raw1 = v256BinImm("vpblendd", 0x24, Dwords8, v256BinImm("vpblendd", 0x92, Dwords8, r2, r0), r1);
    const raw2 = v256BinImm("vpblendd", 0x24, Dwords8, v256BinImm("vpblendd", 0x92, Dwords8, r1, r2), r0);
    return .{ vpermd256(raw0, idx0), vpermd256(raw1, idx1), vpermd256(raw2, idx2) };
}

inline fn unpack3QwordPairs(a: Qwords4, b: Qwords4, c: Qwords4) [3]Qwords4 {
    const c0 = v256BinImm("vpblendd", 0xcc, Qwords4, a, b);
    const c1 = asm ("vpalignr $8, %[lo], %[hi], %[r]"
        : [r] "=x" (-> Qwords4),
        : [lo] "x" (a),
          [hi] "x" (c),
    );
    const c2 = v256BinImm("vpblendd", 0xcc, Qwords4, b, c);
    return .{ c0, c1, c2 };
}

inline fn load3_256(comptime T: type, src: [*]const u8) [3]@Vector(32 / @sizeOf(T), T) {
    switch (@sizeOf(T)) {
        4 => {
            const r0: Dwords8 = @as(*align(1) const Dwords8, @ptrCast(src + 0)).*;
            const r1: Dwords8 = @as(*align(1) const Dwords8, @ptrCast(src + 32)).*;
            const r2: Dwords8 = @as(*align(1) const Dwords8, @ptrCast(src + 64)).*;
            return @bitCast(unpack3Dwords(r0, r1, r2));
        },
        8 => {
            const a = loadPair128(Qwords4, src, 0, 48);
            const b = loadPair128(Qwords4, src, 16, 64);
            const c = loadPair128Last(Qwords4, src, 32, 80);
            return @bitCast(unpack3QwordPairs(a, b, c));
        },
        else => @compileError("load3_256 handles 32-bit and 64-bit elements"),
    }
}

inline fn unpack3_256(comptime T: type, rows: [3]Bytes32) [3]@Vector(32 / @sizeOf(T), T) {
    switch (@sizeOf(T)) {
        4 => return @bitCast(unpack3Dwords(@bitCast(rows[0]), @bitCast(rows[1]), @bitCast(rows[2]))),
        8 => {
            const a: Qwords4 = @bitCast(joinLanes128(rows[0], rows[1], 0, 1));
            const b: Qwords4 = @bitCast(joinLanes128(rows[0], rows[2], 1, 0));
            const c: Qwords4 = @bitCast(joinLanes128(rows[1], rows[2], 0, 1));
            return @bitCast(unpack3QwordPairs(a, b, c));
        },
        else => @compileError("unpack3_256 handles 32-bit and 64-bit elements"),
    }
}

inline fn pack3_256(comptime T: type, values: [3]@Vector(32 / @sizeOf(T), T)) [3]Bytes32 {
    switch (@sizeOf(T)) {
        4 => {
            const idx0: Dwords8 = .{ 0, 3, 6, 1, 4, 7, 2, 5 };
            const idx1: Dwords8 = .{ 5, 0, 3, 6, 1, 4, 7, 2 };
            const idx2: Dwords8 = .{ 2, 5, 0, 3, 6, 1, 4, 7 };
            const p0 = vpermd256(@bitCast(values[0]), idx0);
            const p1 = vpermd256(@bitCast(values[1]), idx1);
            const p2 = vpermd256(@bitCast(values[2]), idx2);
            return .{
                @bitCast(v256BinImm("vpblendd", 0x24, Dwords8, v256BinImm("vpblendd", 0x92, Dwords8, p0, p1), p2)),
                @bitCast(v256BinImm("vpblendd", 0x24, Dwords8, v256BinImm("vpblendd", 0x92, Dwords8, p2, p0), p1)),
                @bitCast(v256BinImm("vpblendd", 0x24, Dwords8, v256BinImm("vpblendd", 0x92, Dwords8, p1, p2), p0)),
            };
        },
        8 => {
            const v0: Qwords4 = @bitCast(values[0]);
            const v1: Qwords4 = @bitCast(values[1]);
            const v2: Qwords4 = @bitCast(values[2]);
            const a = vpunpckLo(8, v0, v1);
            const b = v256BinImm("vpblendd", 0xcc, Qwords4, v2, v0);
            const c = vpunpckHi(8, v1, v2);
            return .{
                @bitCast(combineLo128(Qwords4, a, b)),
                @bitCast(v256BinImm("vpblendd", 0xf0, Qwords4, c, a)),
                @bitCast(combineHi128(Qwords4, b, c)),
            };
        },
        else => @compileError("pack3_256 handles 32-bit and 64-bit elements"),
    }
}

inline fn store3_256(comptime T: type, dst: [*]u8, values: [3]@Vector(32 / @sizeOf(T), T)) void {
    const rows = pack3_256(T, values);
    inline for (rows, 0..) |row, k| store32(dst, k * 32, row);
}

// 4-channel 256-bit AVX2 Load, Store, Pack & Unpack (128 bytes)

pub inline fn transpose4x4InLaneDwords(a: Dwords8, b: Dwords8, c: Dwords8, d: Dwords8) [4]Dwords8 {
    const t0 = vpunpckLo(4, a, b);
    const t1 = vpunpckHi(4, a, b);
    const t2 = vpunpckLo(4, c, d);
    const t3 = vpunpckHi(4, c, d);
    return .{ vpunpckLo(8, t0, t2), vpunpckHi(8, t0, t2), vpunpckLo(8, t1, t3), vpunpckHi(8, t1, t3) };
}

inline fn unpack4Pairs(comptime T: type, a_bytes: Bytes32, b_bytes: Bytes32, c_bytes: Bytes32, d_bytes: Bytes32) [4]@Vector(32 / @sizeOf(T), T) {
    switch (@sizeOf(T)) {
        1 => {
            const lm = [16]u8{ 0, 4, 8, 12, 1, 5, 9, 13, 2, 6, 10, 14, 3, 7, 11, 15 };
            const m: Bytes32 = lm ++ lm;
            return @bitCast(transpose4x4InLaneDwords(@bitCast(vpshufb256(a_bytes, m)), @bitCast(vpshufb256(b_bytes, m)), @bitCast(vpshufb256(c_bytes, m)), @bitCast(vpshufb256(d_bytes, m))));
        },
        2 => {
            const a: Words16 = @bitCast(a_bytes);
            const b: Words16 = @bitCast(b_bytes);
            const c: Words16 = @bitCast(c_bytes);
            const d: Words16 = @bitCast(d_bytes);
            const t0 = vpunpckLo(2, a, c);
            const t1 = vpunpckHi(2, a, c);
            const t2 = vpunpckLo(2, b, d);
            const t3 = vpunpckHi(2, b, d);
            const m0 = vpunpckLo(2, t0, t1);
            const m1 = vpunpckHi(2, t0, t1);
            const m2 = vpunpckLo(2, t2, t3);
            const m3 = vpunpckHi(2, t2, t3);
            return .{ @bitCast(vpunpckLo(4, m0, m2)), @bitCast(vpunpckHi(4, m0, m2)), @bitCast(vpunpckLo(4, m1, m3)), @bitCast(vpunpckHi(4, m1, m3)) };
        },
        4 => return @bitCast(transpose4x4InLaneDwords(@bitCast(a_bytes), @bitCast(b_bytes), @bitCast(c_bytes), @bitCast(d_bytes))),
        8 => {
            const a: Qwords4 = @bitCast(a_bytes);
            const b: Qwords4 = @bitCast(b_bytes);
            const c: Qwords4 = @bitCast(c_bytes);
            const d: Qwords4 = @bitCast(d_bytes);
            return .{ @bitCast(vpunpckLo(8, a, c)), @bitCast(vpunpckHi(8, a, c)), @bitCast(vpunpckLo(8, b, d)), @bitCast(vpunpckHi(8, b, d)) };
        },
        else => @compileError("unsupported element size"),
    }
}

inline fn load4_256(comptime T: type, src: [*]const u8) [4]@Vector(32 / @sizeOf(T), T) {
    return unpack4Pairs(T, loadPair128(Bytes32, src, 0, 64), loadPair128(Bytes32, src, 16, 80), loadPair128(Bytes32, src, 32, 96), loadPair128Last(Bytes32, src, 48, 112));
}

inline fn unpack4_256(comptime T: type, rows: [4]Bytes32) [4]@Vector(32 / @sizeOf(T), T) {
    return unpack4Pairs(T, combineLo128(Bytes32, rows[0], rows[2]), combineHi128(Bytes32, rows[0], rows[2]), combineLo128(Bytes32, rows[1], rows[3]), combineHi128(Bytes32, rows[1], rows[3]));
}

inline fn pack4_256(comptime T: type, values: [4]@Vector(32 / @sizeOf(T), T)) [4]Bytes32 {
    const V = @Vector(32 / @sizeOf(T), T);
    if (@sizeOf(T) == 8) {
        const q0 = vpunpckLo(8, @as(Qwords4, @bitCast(values[0])), @as(Qwords4, @bitCast(values[1])));
        const q1 = vpunpckLo(8, @as(Qwords4, @bitCast(values[2])), @as(Qwords4, @bitCast(values[3])));
        const q2 = vpunpckHi(8, @as(Qwords4, @bitCast(values[0])), @as(Qwords4, @bitCast(values[1])));
        const q3 = vpunpckHi(8, @as(Qwords4, @bitCast(values[2])), @as(Qwords4, @bitCast(values[3])));
        return .{ @bitCast(combineLo128(Qwords4, q0, q1)), @bitCast(combineLo128(Qwords4, q2, q3)), @bitCast(combineHi128(Qwords4, q0, q1)), @bitCast(combineHi128(Qwords4, q2, q3)) };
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
    return .{
        @bitCast(combineLo128(V, q0, q1)),
        @bitCast(combineLo128(V, q2, q3)),
        @bitCast(combineHi128(V, q0, q1)),
        @bitCast(combineHi128(V, q2, q3)),
    };
}

inline fn store4_256(comptime T: type, dst: [*]u8, values: [4]@Vector(32 / @sizeOf(T), T)) void {
    const rows = pack4_256(T, values);
    inline for (rows, 0..) |row, k| store32(dst, k * 32, row);
}

pub inline fn load256(comptime T: type, comptime channels: usize, src: [*]const u8) [channels]@Vector(32 / @sizeOf(T), T) {
    return switch (channels) {
        2 => load2_256(T, src),
        3 => load3_256(T, src),
        4 => load4_256(T, src),
        8 => c8.load8_256(@This(), T, src),
        else => @compileError("unsupported channel count"),
    };
}

pub inline fn store256(comptime T: type, comptime channels: usize, dst: [*]u8, values: [channels]@Vector(32 / @sizeOf(T), T)) void {
    switch (channels) {
        2 => store2_256(T, dst, values),
        3 => store3_256(T, dst, values),
        4 => store4_256(T, dst, values),
        8 => c8.store8_256(@This(), T, dst, values),
        else => @compileError("unsupported channel count"),
    }
}

pub inline fn unpack256(comptime T: type, comptime channels: usize, rows: [channels]Bytes32) [channels]@Vector(32 / @sizeOf(T), T) {
    return switch (channels) {
        2 => unpack2_256(T, rows),
        3 => unpack3_256(T, rows),
        4 => unpack4_256(T, rows),
        8 => c8.unpack8_256(@This(), T, rows),
        else => @compileError("unsupported channel count"),
    };
}

pub inline fn pack256(comptime T: type, comptime channels: usize, values: [channels]@Vector(32 / @sizeOf(T), T)) [channels]Bytes32 {
    return switch (channels) {
        2 => pack2_256(T, values),
        3 => pack3_256(T, values),
        4 => pack4_256(T, values),
        8 => c8.pack8_256(@This(), T, values),
        else => @compileError("unsupported channel count"),
    };
}
