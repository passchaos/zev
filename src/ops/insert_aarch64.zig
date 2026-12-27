//! AArch64 NEON Block.insertAndShiftRight and Block.storeWithInsert kernels.
const std = @import("std");
const builtin = @import("builtin");
const neon = @import("../intrinsics/aarch64.zig");
const tbl = @import("insert_tables_x86.zig");

const is_aarch64 = builtin.cpu.arch == .aarch64 and builtin.cpu.arch.endian() == .little and builtin.zig_backend == .stage2_llvm;
const has_neon = is_aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);

const Half = tbl.Half;
const Bytes = tbl.Bytes;

inline fn keep(comptime V: type, v: V) V {
    return asm (""
        : [out] "=w" (-> V),
        : [in] "0" (v),
    );
}

pub fn supported(comptime T: type, comptime n: usize) bool {
    if (!has_neon or n < 2) return false;
    const vec_bytes = n * @sizeOf(T);
    return vec_bytes >= 8 and vec_bytes <= 64;
}

pub fn supportsStore(comptime T: type, comptime n: usize) bool {
    if (!has_neon or n < 2) return false;
    const vec_bytes = n * @sizeOf(T);
    if (vec_bytes > 64) return false;
    return n == 2 or vec_bytes >= 8;
}

inline fn shiftIn128(comptime elem_size: usize, carry: Half, input: Half) Half {
    const mask = comptime blk: {
        var m: [16]i32 = undefined;
        for (0..16) |i| {
            m[i] = if (i < elem_size) @intCast(16 - elem_size + i) else -@as(i32, @intCast(1 + i - elem_size));
        }
        break :blk m;
    };
    return @shuffle(u8, carry, input, mask);
}

inline fn shuffleBytes32(value: Bytes, control: Bytes) Bytes {
    return std.simd.join(
        neon.tableLookup(std.simd.extract(value, 0, 16), std.simd.extract(control, 0, 16)),
        neon.tableLookup(std.simd.extract(value, 16, 16), std.simd.extract(control, 16, 16)),
    );
}

pub inline fn insert(comptime T: type, comptime n: usize, value: @Vector(n, T), position: std.math.IntFittingRange(0, n - 1), inserted: T) @Vector(n, T) {
    const elem_size = @sizeOf(T);
    const vec_bytes = n * elem_size;

    if (comptime vec_bytes == 8) {
        const Wide = @Vector(2 * n, T);
        const extend = comptime blk: {
            var m: [2 * n]i32 = @splat(0);
            for (0..n) |i| m[i] = @intCast(i);
            break :blk m;
        };
        var wide = keep(Wide, @shuffle(T, value, undefined, extend));
        wide[n - 1] = inserted;
        const shuf: Wide = @bitCast(neon.tableLookup(@bitCast(wide), tbl.ControlTable8In16(T, n).rows[position]));
        return @shuffle(T, shuf, undefined, std.simd.iota(i32, n));
    }

    if (comptime vec_bytes == 16) {
        var input = keep(@Vector(n, T), value);
        input[n - 1] = inserted;
        return @bitCast(neon.tableLookup(@bitCast(input), tbl.ControlTable(T, n).rows[position]));
    }

    if (comptime vec_bytes == 32) {
        const half = n / 2;
        const lo: Half = @bitCast(keep(@Vector(half, T), std.simd.extract(value, 0, half)));
        const hi: Half = @bitCast(keep(@Vector(half, T), std.simd.extract(value, half, half)));
        const w_hi = shiftIn128(elem_size, lo, hi);
        const ctrl = tbl.Ssse3ControlTable32(T, n).rows[position];
        const fill: Half = @bitCast(@as(@Vector(half, T), @splat(inserted)));
        const out_lo = neon.tableLookup(lo ^ fill, ctrl[0]) ^ fill;
        const out_hi = neon.tableLookup(w_hi ^ fill, ctrl[1]) ^ fill;
        return @bitCast(std.simd.join(out_lo, out_hi));
    }

    // vec_bytes == 64
    const half = n / 2;
    const lo = std.simd.extract(value, 0, half);
    const hi = std.simd.extract(value, half, half);
    const Bits = @Int(.unsigned, @bitSizeOf(T));
    const carry_bits: Bits = @bitCast(lo[half - 1]);
    const ins_bits: Bits = @bitCast(inserted);
    const pos: usize = position;
    const in_lo = pos < half;
    const lo_pos: std.math.IntFittingRange(0, half - 1) = @intCast(@min(pos, half - 1));
    const hi_pos: std.math.IntFittingRange(0, half - 1) = @intCast(pos -| half);
    const lo_ins: T = @bitCast(if (in_lo) ins_bits else carry_bits);
    const hi_ins: T = @bitCast(if (in_lo) carry_bits else ins_bits);
    return std.simd.join(
        insert(T, half, lo, lo_pos, lo_ins),
        insert(T, half, hi, hi_pos, hi_ins),
    );
}

inline fn shuffleBytesSmall(comptime vec_bytes: usize, value: @Vector(vec_bytes, u8), control: @Vector(vec_bytes, u8)) @Vector(vec_bytes, u8) {
    if (comptime vec_bytes == 16) return neon.tableLookup(value, control);
    comptime std.debug.assert(vec_bytes == 8);
    const pad = [16]i32{ 0, 1, 2, 3, 4, 5, 6, 7, 0, 1, 2, 3, 4, 5, 6, 7 };
    const cut = [8]i32{ 0, 1, 2, 3, 4, 5, 6, 7 };
    const res16 = neon.tableLookup(@shuffle(u8, value, undefined, pad), @shuffle(u8, control, undefined, pad));
    return @shuffle(u8, res16, undefined, cut);
}

inline fn storeBytes(comptime n: usize, out: *[n + 1]u8, input: @Vector(n, u8), position: usize, byte: u8) void {
    if (n <= 16) {
        const endpoint = (position & (n - 1)) == 0;
        if (@extern(*const fn (bool) callconv(.c) bool, .{ .name = "llvm.is.constant.i1" })(endpoint) and endpoint) {
            const start: usize = @intFromBool(position == 0);
            out[start..][0..n].* = input;
            out[position] = byte;
            return;
        }
        out[1..][0..n].* = input;
        out[0..n].* = shuffleBytesSmall(n, input, tbl.ControlTable(u8, n).rows[position]);
        out[position] = byte;
        return;
    }
    const offset: usize = @intFromBool(position < 16);
    out[1 - offset ..][0..32].* = input;
    out[offset..][0..32].* = shuffleBytes32(input, tbl.HalfStoreTable32U8().rows[position]);
    out[position] = byte;
}

pub inline fn store(comptime T: type, comptime n: usize, out: *[n + 1]T, value: @Vector(n, T), position: usize, inserted: T) void {
    const elem_size = @sizeOf(T);
    const vec_bytes = n * elem_size;

    if (comptime n == 2) {
        const v0 = value[0];
        const v1 = value[1];
        out[0] = v0;
        out[1] = if (position < 2) v0 else v1;
        out[2] = v1;
        out[position] = inserted;
        return;
    }

    if (comptime vec_bytes == 64) {
        const half = n / 2;
        const lo = std.simd.extract(value, 0, half);
        const hi = std.simd.extract(value, half, half);
        if (position < half) {
            out[half + 1 ..][0..half].* = hi;
            store(T, half, out[0 .. half + 1], lo, position, inserted);
        } else {
            out[0..half].* = lo;
            store(T, half, out[half .. n + 1], hi, position - half, inserted);
        }
        return;
    }

    if (comptime (T == u8 or T == i8)) {
        storeBytes(n, @ptrCast(out), @bitCast(value), position, @bitCast(inserted));
        return;
    }

    if (comptime vec_bytes <= 16) {
        out[0..n].* = value;
        out[1..][0..n].* = @bitCast(shuffleBytesSmall(vec_bytes, @bitCast(value), tbl.ShortStoreTable(T, n).rows[position]));
        out[position] = inserted;
        return;
    }

    // vec_bytes == 32
    const mid: T = if (position > n / 2) value[n / 2] else value[n / 2 - 1];
    out[0] = value[0];
    out[1..][0..n].* = @bitCast(shuffleBytes32(@bitCast(value), tbl.FullStoreTable32(T, n).rows[position]));
    out[n / 2] = mid;
    out[position] = inserted;
}
