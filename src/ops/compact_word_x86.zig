const std = @import("std");
const compact_x86 = @import("compact_x86.zig");
const avx2 = @import("../intrinsics/x86_avx2.zig");

const Bytes16 = @Vector(16, u8);
const Bytes32 = @Vector(32, u8);

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    return (lanes == 8 or lanes == 16) and (T == u16 or T == i16) and
        compact_x86.supported(u8, 8);
}

// Materialize bitcast vector predicates into one scalar register once so LLVM
// does not re-emit duplicate VEXTRACTI128/VPACKSSWB/VPMOVMSKB sequences for
// each consumer (zero-check, low/high byte split, popcount). For scalar bitmap
// inputs already in a GPR this emits zero instructions.
pub inline fn scalarBits(comptime U: type, bits: U) U {
    return asm (""
        : [out] "=r" (-> U),
        : [in] "0" (bits),
    );
}

// Direct 16-byte VPSHUFB controls for 8-lane 16-bit compaction.
// Active lanes pack to low words in order; unused bytes carry 0x80 so VPSHUFB
// zeros the suffix in a single instruction.
pub const compress8_controls: [256]Bytes16 align(64) = blk: {
    @setEvalBranchQuota(20_000);
    var table: [256]Bytes16 = undefined;
    for (&table, 0..) |*row, bits| {
        var bytes: [16]u8 = @splat(0x80);
        var rank: usize = 0;
        for (0..8) |lane| {
            if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
                bytes[2 * rank] = @intCast(2 * lane);
                bytes[2 * rank + 1] = @intCast(2 * lane + 1);
                rank += 1;
            }
        }
        row.* = bytes;
    }
    break :blk table;
};

// Store-oriented 8-lane controls for exact overlapping prefix stores:
// - count >= 4: words 0..3 hold selected[0..4], words 4..7 hold selected[count-4..count]
// - count in 2..3: words 0..1 hold selected[0..2], words 2..3 hold selected[count-2..count]
// - count == 1: word 0 holds selected[0]
pub const overlap_store8_controls: [256]Bytes16 align(64) = blk: {
    @setEvalBranchQuota(20_000);
    var table: [256]Bytes16 = undefined;
    for (&table, 0..) |*row, bits| {
        var sel: [8]u8 = @splat(0);
        var count: usize = 0;
        for (0..8) |lane| {
            if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
                sel[count] = @intCast(lane);
                count += 1;
            }
        }
        var bytes: [16]u8 = @splat(0x80);
        if (count >= 4) {
            for (0..4) |i| {
                const lo = sel[i];
                const hi = sel[count - 4 + i];
                bytes[2 * i] = 2 * lo;
                bytes[2 * i + 1] = 2 * lo + 1;
                bytes[8 + 2 * i] = 2 * hi;
                bytes[8 + 2 * i + 1] = 2 * hi + 1;
            }
        } else if (count >= 2) {
            for (0..2) |i| {
                const lo = sel[i];
                const hi = sel[count - 2 + i];
                bytes[2 * i] = 2 * lo;
                bytes[2 * i + 1] = 2 * lo + 1;
                bytes[4 + 2 * i] = 2 * hi;
                bytes[4 + 2 * i + 1] = 2 * hi + 1;
            }
        } else if (count == 1) {
            bytes[0] = 2 * sel[0];
            bytes[1] = 2 * sel[0] + 1;
        }
        row.* = bytes;
    }
    break :blk table;
};

// Shift a duplicated high-half [c_hi | c_hi] left by k (0..8) 16-bit words
// across the 256-bit register, zeroing bytes outside [2*k .. 2*k+16).
const shift_hi_controls: [9]Bytes32 align(64) = blk: {
    var table: [9]Bytes32 = undefined;
    for (&table, 0..) |*row, k| {
        var bytes: [32]u8 = @splat(0x80);
        const shift = 2 * k;
        for (shift..16) |dst_b| {
            bytes[dst_b] = @intCast(dst_b - shift);
        }
        for (0..shift) |dst_b| {
            bytes[16 + dst_b] = @intCast(16 - shift + dst_b);
        }
        row.* = bytes;
    }
    break :blk table;
};

// Extract 16 bytes starting at word offset s (0..8) from a 32-byte packed
// vector [lo16 | hi16]: lane 0 selects lo16[2*s..16], lane 1 selects hi16[0..2*s].
pub const align_hi_controls: [9]Bytes32 align(64) = blk: {
    var table: [9]Bytes32 = undefined;
    for (&table, 0..) |*row, s| {
        var bytes: [32]u8 = @splat(0x80);
        const shift = 2 * s;
        for (0..16 - shift) |dst_b| {
            bytes[dst_b] = @intCast(shift + dst_b);
        }
        for (0..shift) |i| {
            bytes[16 + (16 - shift) + i] = @intCast(i);
        }
        row.* = bytes;
    }
    break :blk table;
};

// Extract the trailing 8 bytes (4 words) at word offset s (0..3) from a 16-byte vector.
const tail8_controls: [4]Bytes16 align(64) = blk: {
    var table: [4]Bytes16 = undefined;
    for (&table, 0..) |*row, s| {
        var bytes: [16]u8 = @splat(0x80);
        for (0..8) |i| bytes[i] = @intCast(2 * s + i);
        row.* = bytes;
    }
    break :blk table;
};

pub inline fn compress(comptime T: type, comptime lanes: usize, value: @Vector(lanes, T), bits: u16) @Vector(lanes, T) {
    if (lanes == 8) return compress8(T, value, @truncate(bits));
    return compress16(T, value, bits);
}

inline fn compress8(comptime T: type, value: @Vector(8, T), bits: u8) @Vector(8, T) {
    return @bitCast(avx2.shuffleBytes128(@bitCast(value), compress8_controls[bits]));
}

inline fn compress16(comptime T: type, value: @Vector(16, T), bits_in: u16) @Vector(16, T) {
    const bits = scalarBits(u16, bits_in);
    const lo_bits: u8 = @truncate(bits);
    const hi_bits: u8 = @truncate(bits >> 8);
    const k: usize = @popCount(lo_bits);
    const raw: Bytes32 = @bitCast(value);
    const v_lo = std.simd.extract(raw, 0, 16);
    const v_hi = std.simd.extract(raw, 16, 16);
    const c_lo = avx2.shuffleBytes128(v_lo, compress8_controls[lo_bits]);
    const c_hi = avx2.shuffleBytes128(v_hi, compress8_controls[hi_bits]);
    const hi_dup = std.simd.join(c_hi, c_hi);
    const hi_shifted = avx2.shuffleBytes(hi_dup, shift_hi_controls[k]);
    const lo_zext = std.simd.join(c_lo, @as(Bytes16, @splat(0)));
    return @bitCast(lo_zext | hi_shifted);
}

pub inline fn store(comptime T: type, comptime lanes: usize, dst: []T, value: @Vector(lanes, T), bits: u16) usize {
    if (lanes == 8) return store8(T, dst, value, @truncate(bits));
    return store16(T, dst, value, bits);
}

inline fn store8(comptime T: type, dst: []T, value: @Vector(8, T), bits_in: u8) usize {
    const bits = scalarBits(u8, bits_in);
    if (bits == 0) {
        @branchHint(.unlikely);
        return 0;
    }
    const count: usize = @popCount(bits);
    std.debug.assert(dst.len >= count);
    const packed_bytes = avx2.shuffleBytes128(@bitCast(value), overlap_store8_controls[bits]);
    if (count >= 4) {
        const lanes64: @Vector(2, f64) = @bitCast(packed_bytes);
        @as(*align(@alignOf(T)) f64, @ptrCast(dst.ptr)).* = lanes64[0];
        @as(*align(@alignOf(T)) f64, @ptrCast(dst.ptr + (count - 4))).* = lanes64[1];
    } else if (count >= 2) {
        const lanes32: @Vector(4, u32) = @bitCast(packed_bytes);
        @as(*align(@alignOf(T)) u32, @ptrCast(dst.ptr)).* = lanes32[0];
        @as(*align(@alignOf(T)) u32, @ptrCast(dst.ptr + (count - 2))).* = lanes32[1];
    } else {
        const words: @Vector(8, T) = @bitCast(packed_bytes);
        dst.ptr[0] = words[0];
    }
    return count;
}

inline fn store16(comptime T: type, dst: []T, value: @Vector(16, T), bits_in: u16) usize {
    const bits = scalarBits(u16, bits_in);
    if (bits == 0) {
        @branchHint(.unlikely);
        return 0;
    }
    const count: usize = @popCount(bits);
    std.debug.assert(dst.len >= count);
    const packed_vec: Bytes32 = @bitCast(compress16(T, value, bits));
    const lo = std.simd.extract(packed_vec, 0, 16);
    if (count >= 8) {
        @as(*align(@alignOf(T)) Bytes16, @ptrCast(dst.ptr)).* = lo;
        const aligned = avx2.shuffleBytes(packed_vec, align_hi_controls[count - 8]);
        const tail = std.simd.extract(aligned, 0, 16) | std.simd.extract(aligned, 16, 16);
        @as(*align(@alignOf(T)) Bytes16, @ptrCast(dst.ptr + (count - 8))).* = tail;
    } else if (count >= 4) {
        const tail8 = avx2.shuffleBytes128(lo, tail8_controls[count - 4]);
        @as(*align(@alignOf(T)) f64, @ptrCast(dst.ptr)).* = @as(@Vector(2, f64), @bitCast(lo))[0];
        @as(*align(@alignOf(T)) f64, @ptrCast(dst.ptr + (count - 4))).* = @as(@Vector(2, f64), @bitCast(tail8))[0];
    } else if (count >= 2) {
        const qword: u64 = @as(@Vector(2, u64), @bitCast(lo))[0];
        @as(*align(@alignOf(T)) u32, @ptrCast(dst.ptr)).* = @truncate(qword);
        const hi32: u32 = @truncate(if (count == 3) qword >> 16 else qword);
        @as(*align(@alignOf(T)) u32, @ptrCast(dst.ptr + (count - 2))).* = hi32;
    } else {
        const words: @Vector(8, T) = @bitCast(lo);
        dst.ptr[0] = words[0];
    }
    return count;
}
