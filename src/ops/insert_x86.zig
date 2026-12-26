//! x86-64 Block.insertAndShiftRight register kernels and public insert/storeWithInsert façade.
const std = @import("std");
const avx2 = @import("../intrinsics/x86_avx2.zig");
const numeric_x86 = @import("numeric_x86.zig");
const tbl = @import("insert_tables_x86.zig");
const store_mod = @import("insert_store_x86.zig");

const has_sse2 = tbl.has_sse2;
const has_ssse3 = tbl.has_ssse3;
const has_avx2 = tbl.has_avx2;

const Half = tbl.Half;
const Bytes = tbl.Bytes;
const Dwords8 = tbl.Dwords8;

const keep128 = tbl.keep128;
const keep256 = tbl.keep256;

pub const supportsStore = store_mod.supportsStore;
pub const store = store_mod.store;

pub fn supported(comptime T: type, comptime n: usize) bool {
    if (!has_sse2 or n < 2) return false;
    const vec_bytes = n * @sizeOf(T);
    return vec_bytes >= 8 and vec_bytes <= 64;
}

// Within each 128-bit half of a 256-bit register, take the last elem_size bytes of carry and first (16 - elem_size) bytes of input.
inline fn shiftIn(comptime elem_size: usize, carry: Bytes, input: Bytes) Bytes {
    const mask = comptime blk: {
        var m: [32]i32 = undefined;
        for (0..16) |i| {
            m[i] = if (i < elem_size) @intCast(16 - elem_size + i) else -@as(i32, @intCast(1 + i - elem_size));
            m[16 + i] = if (i < elem_size) @intCast(32 - elem_size + i) else -@as(i32, @intCast(17 + i - elem_size));
        }
        break :blk m;
    };
    return @shuffle(u8, carry, input, mask);
}

// 128-bit palignr $(16 - elem_size) for SSSE3.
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

// Pure SSE2 128-bit byte shift: uses pslldq $(elem_size) and psrldq $(16 - elem_size) + por.
inline fn shiftInSse2(comptime elem_size: usize, comptime has_carry: bool, carry: Half, input: Half) Half {
    const zero: Half = @splat(0);
    const shl_mask = comptime blk: {
        var m: [16]i32 = undefined;
        for (0..16) |i| m[i] = if (i < elem_size) @intCast(i) else ~@as(i32, @intCast(i - elem_size));
        break :blk m;
    };
    const shl = @shuffle(u8, zero, input, shl_mask);
    if (!has_carry) return shl;
    const shr_mask = comptime blk: {
        var m: [16]i32 = undefined;
        for (0..16) |i| m[i] = if (i < elem_size) @intCast(16 - elem_size + i) else ~@as(i32, @intCast(i));
        break :blk m;
    };
    const shr = @shuffle(u8, carry, zero, shr_mask);
    return shl | shr;
}

inline fn xorBlend128(base_v: Half, alt_v: Half, mask: Half) Half {
    const masked = keep128(Half, (base_v ^ alt_v) & mask);
    return base_v ^ masked;
}

inline fn insertSse2Chunk16(
    comptime elem_size: usize,
    comptime has_carry: bool,
    carry: Half,
    chunk: Half,
    fill: Half,
    masks: [2]Half,
) Half {
    const shifted = shiftInSse2(elem_size, has_carry, carry, chunk);
    const t = xorBlend128(fill, chunk, masks[0]);
    return xorBlend128(t, shifted, masks[1]);
}

inline fn insertSse2(comptime T: type, comptime n: usize, value: @Vector(n, T), position: usize, inserted: T) @Vector(n, T) {
    const elem_size = @sizeOf(T);
    const vec_bytes = n * elem_size;
    if (comptime n == 2) {
        const Bits = @Int(.unsigned, @bitSizeOf(T));
        const v0: Bits = @bitCast(value[0]);
        const ins: Bits = @bitCast(inserted);
        const out: @Vector(2, Bits) = .{
            if (position == 0) ins else v0,
            if (position == 0) v0 else ins,
        };
        return @bitCast(out);
    }
    const chunk_n = 16 / elem_size;
    const fill: Half = @bitCast(@as(@Vector(chunk_n, T), @splat(inserted)));
    const row = tbl.Sse2BlendTable(T, n).rows[position];
    if (comptime vec_bytes == 8) {
        const Wide = @Vector(2 * n, T);
        const extend = comptime blk: {
            var m: [2 * n]i32 = @splat(0);
            for (0..n) |i| m[i] = @intCast(i);
            break :blk m;
        };
        const wide: Half = @bitCast(keep128(Wide, @shuffle(T, value, undefined, extend)));
        const out_wide: Wide = @bitCast(insertSse2Chunk16(elem_size, false, undefined, wide, fill, row[0]));
        return @shuffle(T, out_wide, undefined, std.simd.iota(i32, n));
    }
    const num_chunks = vec_bytes / 16;
    const raw_chunks: [num_chunks]@Vector(chunk_n, T) = @bitCast(value);
    var chunks: [num_chunks]Half = undefined;
    inline for (0..num_chunks) |k| chunks[k] = @bitCast(keep128(@Vector(chunk_n, T), raw_chunks[k]));
    var out: [num_chunks]Half = undefined;
    inline for (0..num_chunks) |k| {
        const carry: Half = if (k == 0) undefined else chunks[k - 1];
        out[k] = insertSse2Chunk16(elem_size, k != 0, carry, chunks[k], fill, row[k]);
    }
    return @bitCast(out);
}

pub inline fn insert(comptime T: type, comptime n: usize, value: @Vector(n, T), position: std.math.IntFittingRange(0, n - 1), inserted: T) @Vector(n, T) {
    const elem_size = @sizeOf(T);
    const vec_bytes = n * elem_size;

    if (comptime !has_ssse3) {
        return insertSse2(T, n, value, position, inserted);
    }

    if (comptime vec_bytes == 8) {
        const Wide = @Vector(2 * n, T);
        const extend = comptime blk: {
            var m: [2 * n]i32 = @splat(0);
            for (0..n) |i| m[i] = @intCast(i);
            break :blk m;
        };
        var wide = keep128(Wide, @shuffle(T, value, undefined, extend));
        wide[n - 1] = inserted;
        const shuf: Wide = @bitCast(avx2.shuffleBytes128(@bitCast(wide), tbl.ControlTable8In16(T, n).rows[position]));
        return @shuffle(T, shuf, undefined, std.simd.iota(i32, n));
    }

    if (comptime vec_bytes == 16) {
        return tbl.insert16Ssse3(T, n, value, position, inserted);
    }

    if (comptime vec_bytes == 32) {
        if (comptime has_avx2 and elem_size >= 4) {
            const ctrl = tbl.DwordInsertTable32(T, n).rows[position];
            const shifted = avx2.permuteDwords(@bitCast(value), ctrl);
            const fill: @Vector(8, f32) = @bitCast(@as(@Vector(n, T), @splat(inserted)));
            return @bitCast(numeric_x86.blendvPs256(@bitCast(shifted), fill, @bitCast(ctrl)));
        }
        if (comptime has_avx2) {
            const input = keep256(@Vector(n, T), value);
            const input_bytes: Bytes = @bitCast(input);
            const low = std.simd.extract(input_bytes, 0, 16);
            const windows = shiftIn(elem_size, keep256(Bytes, std.simd.join(low, low)), input_bytes);
            const control = tbl.ControlTable(T, n).rows[position];
            if (comptime elem_size == 1) {
                const byte: u8 = @bitCast(inserted);
                if (@extern(*const fn (u8) callconv(.c) bool, .{ .name = "llvm.is.constant.i8" })(byte) and byte <= 240) {
                    const at_position = control -| @as(Bytes, @splat(~byte));
                    return @bitCast(avx2.shuffleBytes(windows, control) | at_position);
                }
            }
            const fill: Bytes = @bitCast(@as(@Vector(n, T), @splat(inserted)));
            return @bitCast(avx2.shuffleBytes(windows ^ fill, control) ^ fill);
        }
        const half = n / 2;
        const lo: Half = @bitCast(keep128(@Vector(half, T), std.simd.extract(value, 0, half)));
        const hi: Half = @bitCast(keep128(@Vector(half, T), std.simd.extract(value, half, half)));
        const w_hi = shiftIn128(elem_size, lo, hi);
        const ctrl = tbl.Ssse3ControlTable32(T, n).rows[position];
        const fill: Half = @bitCast(@as(@Vector(half, T), @splat(inserted)));
        const out_lo = avx2.shuffleBytes128(lo ^ fill, ctrl[0]) ^ fill;
        const out_hi = avx2.shuffleBytes128(w_hi ^ fill, ctrl[1]) ^ fill;
        return @bitCast(std.simd.join(out_lo, out_hi));
    }

    // vec_bytes == 64
    const half = n / 2;
    if (comptime has_avx2 and elem_size >= 4) {
        const lo: Dwords8 = @bitCast(keep256(@Vector(half, T), std.simd.extract(value, 0, half)));
        const hi: Dwords8 = @bitCast(keep256(@Vector(half, T), std.simd.extract(value, half, half)));
        const hi_in: Dwords8 = if (elem_size == 4)
            @shuffle(i32, hi, lo, [8]i32{ 0, 1, 2, 3, 4, 5, 6, ~@as(i32, 7) })
        else
            @shuffle(i32, hi, lo, [8]i32{ 0, 1, 2, 3, 4, 5, ~@as(i32, 6), ~@as(i32, 7) });
        const ctrl = tbl.DwordInsertTable64(T, n).rows[position];
        const s_lo = avx2.permuteDwords(lo, ctrl[0]);
        const s_hi = avx2.permuteDwords(hi_in, ctrl[1]);
        const fill: @Vector(8, f32) = @bitCast(@as(@Vector(half, T), @splat(inserted)));
        const out_lo = numeric_x86.blendvPs256(@bitCast(s_lo), fill, @bitCast(ctrl[0]));
        const out_hi = numeric_x86.blendvPs256(@bitCast(s_hi), fill, @bitCast(ctrl[1]));
        return @bitCast([2]@Vector(8, f32){ out_lo, out_hi });
    }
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
