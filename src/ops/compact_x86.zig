const std = @import("std");
const builtin = @import("builtin");
const avx2 = @import("../intrinsics/x86_avx2.zig");
const compact_bytes = @import("compact_bytes.zig");

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    return (lanes == 8 or lanes == 16 or lanes == 32) and (T == u8 or T == i8) and
        builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
        std.Target.x86.featureSetHasAll(builtin.cpu.features, &.{ .avx2, .popcnt });
}

// Repeat the two exact loads so every lane contains an input byte.
pub inline fn loadPair(comptime T: type, comptime width: usize, first: *const [width]T, second: *const [width]T) @Vector(16, T) {
    const Word = @Int(.unsigned, 8 * width);
    const words: @Vector(2, Word) = .{ @bitCast(first.*), @bitCast(second.*) };
    return @bitCast(std.simd.repeat(16 / width, words));
}

// The destination prefix fits in src and is shorter than lanes.
pub inline fn copyPartialBlock(comptime T: type, comptime lanes: usize, dst: []T, src: []const T) void {
    inline for (.{ 16, 8, 4, 2 }) |width| {
        if (comptime width < lanes) {
            if (dst.len >= width) {
                // The two copies may overlap inside the exact destination prefix.
                const last = dst.len - width;
                dst[0..width].* = src[0..width].*;
                dst[last..][0..width].* = src[last..][0..width].*;
                return;
            }
        }
    }
    if (dst.len != 0) dst[0] = src[0];
}

pub inline fn tryStore(
    comptime T: type,
    comptime lanes: usize,
    dst: []T,
    selected: @Vector(lanes, bool),
    values: @Vector(lanes, T),
) ?usize {
    return tryStoreBits(T, lanes, dst, maskBits(lanes, selected), values);
}

// Store a mixed (non-empty, non-full) 16- or 32-byte block whose count <= dst.len.
pub inline fn storeMixedBitsInline(comptime T: type, comptime lanes: usize, dst: []T, bits: u32, count: usize, values: @Vector(lanes, T)) void {
    var indices: [lanes / 8]u64 = undefined;
    inline for (&indices, 0..) |*permutation, group| {
        const gb: u8 = @truncate(bits >> (group * 8));
        permutation.* = compact_bytes.permutations[gb];
    }
    // PSHUFB indexes within each 16-byte lane.
    const half_offset: @Vector(lanes / 8, u64) = if (lanes == 32)
        .{ 0, 0x0808080808080808, 0, 0x0808080808080808 }
    else
        .{ 0, 0x0808080808080808 };
    const control: @Vector(lanes / 8, u64) = @as(@Vector(lanes / 8, u64), indices) | half_offset;
    const compacted: [lanes / 8]u64 = @bitCast(shuffleBytes(lanes, @bitCast(values), @bitCast(control)));
    const bytes = std.mem.sliceAsBytes(dst);
    var written: usize = 0;
    inline for (compacted, 0..) |word, group| {
        const remaining = count - written;
        const gb: u8 = @truncate(bits >> (group * 8));
        const group_count: usize = if (group == lanes / 8 - 1) remaining else @popCount(gb);
        const tail = bytes[written..];
        if (remaining >= 8) {
            // Later groups replace unused bytes within the final prefix.
            std.mem.writeInt(u64, tail[0..8], word, .little);
        } else {
            compact_bytes.storeHalf(tail[0..group_count], word);
        }
        written += group_count;
    }
}

pub noinline fn storeMixedBitsOutOfLine(comptime T: type, comptime lanes: usize, dst_ptr: [*]T, bits: u32, count: usize, values: @Vector(lanes, T)) void {
    storeMixedBitsInline(T, lanes, dst_ptr[0..count], bits, count, values);
}

pub inline fn tryStoreBits(comptime T: type, comptime lanes: usize, dst: []T, bits: u32, values: @Vector(lanes, T)) ?usize {
    if (comptime !supported(T, lanes))
        @compileError("x86 byte compaction requires 8, 16, or 32 byte lanes and an x86_64 LLVM target with AVX2 and POPCNT");

    if (bits == 0) return 0;
    if (bits == std.math.maxInt(std.meta.Int(.unsigned, lanes))) {
        if (dst.len < lanes) return null;
        dst[0..lanes].* = values;
        return lanes;
    }
    const count: usize = @popCount(bits);
    if (dst.len < count) return null;
    if (lanes == 8) {
        storeSelected8(T, dst[0..count], compact_bytes.permutations[bits], values);
        return count;
    }
    storeMixedBitsInline(T, lanes, dst, bits, count, values);
    return count;
}

// Write exactly the prefix described by dst from the selected lanes.
pub inline fn storeSelected8(comptime T: type, dst: []T, control: u64, values: @Vector(8, T)) void {
    const packed_bytes = shuffleBytes(8, @bitCast(values), @bitCast(control));
    compact_bytes.storeHalf(std.mem.sliceAsBytes(dst), @bitCast(packed_bytes));
}

// Write 1..7 selected bytes from an eight-byte vector without checking 0 or 8.
pub inline fn storeSelectedNonEmptyShort(comptime T: type, dst: []T, control: u64, values: @Vector(8, T)) void {
    std.debug.assert(dst.len >= 1 and dst.len < 8);
    const packed_bytes = shuffleBytes(8, @bitCast(values), @bitCast(control));
    const word: u64 = @bitCast(packed_bytes);
    const bytes = std.mem.sliceAsBytes(dst);
    const n = bytes.len;
    if (n >= 4) {
        const offset: u6 = @intCast((n - 4) * 8);
        std.mem.writeInt(u32, bytes[0..4], @truncate(word), .little);
        std.mem.writeInt(u32, bytes[n - 4 ..][0..4], @truncate(word >> offset), .little);
    } else if (n >= 2) {
        const offset: u6 = @intCast((n - 2) * 8);
        std.mem.writeInt(u16, bytes[0..2], @truncate(word), .little);
        std.mem.writeInt(u16, bytes[n - 2 ..][0..2], @truncate(word >> offset), .little);
    } else {
        bytes[0] = @truncate(word);
    }
}

pub inline fn maskBits(comptime lanes: usize, selected: @Vector(lanes, bool)) u32 {
    if (comptime builtin.cpu.arch == .aarch64) {
        const D = @import("../block.zig").Block(u8, .{ .fixed = lanes });
        return @truncate((D.Mask{ .lanes = selected }).toBits());
    }
    if (lanes == 8) {
        const upper: @Vector(8, bool) = @splat(false);
        return maskBits(16, std.simd.join(selected, upper));
    }
    const Bytes = @Vector(lanes, u8);
    const mask = @select(u8, selected, @as(Bytes, @splat(255)), @as(Bytes, @splat(0)));
    return @extern(*const fn (Bytes) callconv(.c) u32, .{
        .name = if (lanes == 16) "llvm.x86.sse2.pmovmskb.128" else "llvm.x86.avx2.pmovmskb",
    })(mask);
}

// High-half (lanes 8..15) permutation table for register compaction.
// Bit 3 selects the upper eight bytes of a 128-bit lane while keeping 0xff negative.
pub const permutations_hi: [256]u64 align(64) = blk: {
    var table = compact_bytes.permutations;
    for (&table) |*entry| entry.* |= 0x0808_0808_0808_0808;
    break :blk table;
};

// Merge two already-compacted, zero-padded 8-byte halves inside a 128-bit lane.
// Indexed by the low-half population count (0..8); trailing lanes get 0xff -> hardware zero.
pub const merge_16: [9]@Vector(16, u8) align(64) = blk: {
    var table: [9]@Vector(16, u8) = undefined;
    for (&table, 0..) |*row, low_count| {
        var lanes: [16]u8 = @splat(255);
        for (0..low_count) |i| lanes[i] = @intCast(i);
        for (0..8) |j| {
            if (low_count + j < 16) lanes[low_count + j] = @intCast(8 + j);
        }
        row.* = lanes;
    }
    break :blk table;
};

// Sliding 32-byte window for cross-lane shift of a compacted upper 16-byte half.
// Reading shift_h1_window[16 - n_lo ..][0..32] shifts H1 left by n_lo in the low
// 128-bit lane and right by 16 - n_lo in the high 128-bit lane, zeroing unused bytes.
const shift_h1_window: [48]u8 align(64) = blk: {
    var window: [48]u8 = @splat(255);
    for (0..16) |i| window[16 + i] = @intCast(i);
    break :blk window;
};

inline fn compressHalf16(value: @Vector(16, u8), low_bits: u8, high_bits: u8) @Vector(16, u8) {
    const control: @Vector(16, u8) = @bitCast(@Vector(2, u64){
        compact_bytes.permutations[low_bits],
        permutations_hi[high_bits],
    });
    const grouped = avx2.shuffleBytes128(value, control);
    return avx2.shuffleBytes128(grouped, merge_16[@popCount(low_bits)]);
}

/// Branchless, stack-free register byte compaction with zero-filled high lanes.
pub inline fn compress(comptime T: type, comptime lanes: usize, values: @Vector(lanes, T), bits: u32) @Vector(lanes, T) {
    if (comptime !supported(T, lanes))
        @compileError("x86 register byte compaction requires 8, 16, or 32 byte lanes and an x86_64 LLVM target with AVX2 and POPCNT");
    if (lanes == 8) {
        const control: @Vector(8, u8) = @bitCast(compact_bytes.permutations[@as(u8, @truncate(bits))]);
        return @bitCast(shuffleBytes(8, @bitCast(values), control));
    }
    if (lanes == 16) {
        const low_bits: u8 = @truncate(bits);
        const high_bits: u8 = @truncate(bits >> 8);
        return @bitCast(compressHalf16(@bitCast(values), low_bits, high_bits));
    }
    const bytes: @Vector(32, u8) = @bitCast(values);
    const b0: u8 = @truncate(bits);
    const b1: u8 = @truncate(bits >> 8);
    const b2: u8 = @truncate(bits >> 16);
    const b3: u8 = @truncate(bits >> 24);
    const h0 = compressHalf16(std.simd.extract(bytes, 0, 16), b0, b1);
    const h1 = compressHalf16(std.simd.extract(bytes, 16, 16), b2, b3);
    const low_count: usize = @popCount(@as(u16, @truncate(bits)));
    const shift: @Vector(32, u8) = shift_h1_window[16 - low_count ..][0..32].*;
    const low_padded = std.simd.join(h0, @as(@Vector(16, u8), @splat(0)));
    const high_shifted = avx2.shuffleBytes(std.simd.join(h1, h1), shift);
    return @bitCast(low_padded | high_shifted);
}

pub inline fn shuffleBytes(comptime lanes: usize, values: @Vector(lanes, u8), indices: @Vector(lanes, u8)) @Vector(lanes, u8) {
    const shuf128 = if (builtin.cpu.arch == .aarch64) @import("../intrinsics/aarch64.zig").tableLookup else avx2.shuffleBytes128;
    if (lanes == 32) return avx2.shuffleBytes(values, indices);
    if (lanes == 16) return shuf128(values, indices);
    const low = [8]i32{ 0, 1, 2, 3, 4, 5, 6, 7 };
    const extend = low ++ ([_]i32{undefined} ** 8);
    const result = shuf128(@shuffle(u8, values, undefined, extend), @shuffle(u8, indices, undefined, extend));
    return @shuffle(u8, result, undefined, low);
}
