const std = @import("std");
const bytes = @import("compact_bytes.zig");
const compact_x86 = @import("compact_x86.zig");
const avx2 = @import("../intrinsics/x86_avx2.zig");
const permuteDwords = avx2.permuteDwords;
const Bytes16 = @Vector(16, u8);
const Dwords4 = @Vector(4, i32);

pub fn supported(comptime T: type) bool {
    return (@sizeOf(T) == 4 or @sizeOf(T) == 8) and compact_x86.supported(u8, 8);
}

const qword_indices: [16]@Vector(8, u8) = blk: {
    var table: [16]@Vector(8, u8) = undefined;
    for (&table, 0..) |*row, bits| {
        const slots: [8]u8 = @bitCast(bytes.permutations[bits]);
        for (0..4) |i| {
            row[2 * i] = slots[i] *% 2;
            row[2 * i + 1] = row[2 * i] + 1;
        }
    }
    break :blk table;
};

// Only the first popcount(bits) lanes are consumed by the caller.
pub inline fn pack(comptime T: type, value: @Vector(32 / @sizeOf(T), T), bits: @Int(.unsigned, 32 / @sizeOf(T))) @Vector(32 / @sizeOf(T), T) {
    const indices: @Vector(8, u8) = if (@sizeOf(T) == 4) @bitCast(bytes.permutations[bits]) else qword_indices[bits];
    return @bitCast(permuteDwords(@bitCast(value), indices));
}

const Dwords = @Vector(8, i32);
const dword_controls: [256]u64 align(64) = blk: {
    var table = bytes.permutations;
    for (&table) |*row| row.* ^= 0x8080_8080_8080_8080;
    break :blk table;
};

// Full-width control vectors for register compaction avoid per-block
// VPMOVSXBD Port 5 pressure and let LLVM unroll loops without an inline-asm
// barrier, while storeDwords keeps the compact 2 KiB table to avoid extra
// shl/L1D footprint on masked-store loops.
const dword_controls_wide: [256]Dwords align(64) = blk: {
    @setEvalBranchQuota(30_000);
    var table: [256]Dwords = undefined;
    for (&table, dword_controls) |*row, compact| {
        const bytes_signed: @Vector(8, i8) = @bitCast(compact);
        row.* = bytes_signed;
    }
    break :blk table;
};

pub fn supportsDwordBlock(comptime T: type, comptime lanes: usize) bool {
    return lanes == 8 and @sizeOf(T) == 4 and supported(T);
}

pub fn supportsBlock(comptime T: type, comptime lanes: usize) bool {
    const dwords8 = lanes == 8 and @sizeOf(T) == 4;
    const dwords4 = lanes == 4 and @sizeOf(T) == 4;
    const qwords2 = lanes == 2 and @sizeOf(T) == 8;
    return (dwords8 or dwords4 or qwords2) and supported(T);
}

// Direct 256-byte (4 cache line) VPSHUFB controls for 4-lane 32-bit compaction.
// Active lanes pack to low dwords; suffix bytes hold 0x80 so VPSHUFB produces
// positive zero in one instruction.
pub const dword4_shuf: [16]Bytes16 align(64) = blk: {
    var table: [16]Bytes16 = undefined;
    for (&table, 0..) |*row, bits| {
        var shuf: [16]u8 = @splat(0x80);
        var rank: usize = 0;
        for (0..4) |lane| {
            if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
                for (0..4) |k| shuf[4 * rank + k] = @intCast(4 * lane + k);
                rank += 1;
            }
        }
        row.* = shuf;
    }
    break :blk table;
};

// Direct 16-entry VPMASKMOVD prefix masks indexed by raw 4-bit mask so the
// mask load runs in parallel with popcnt instead of depending on it.
const dword4_masks: [16]Dwords4 align(64) = blk: {
    var table: [16]Dwords4 = undefined;
    for (&table, 0..) |*row, bits| {
        const count: usize = @popCount(bits);
        var mask: [4]i32 = .{ 0, 0, 0, 0 };
        for (0..4) |i| if (i < count) {
            mask[i] = -1;
        };
        row.* = mask;
    }
    break :blk table;
};

// Single-cache-line VPSHUFB controls for 2-lane 64-bit register compaction.
pub const qword2_compress_controls: [4]Bytes16 align(64) = blk: {
    var table: [4]Bytes16 = undefined;
    for (&table, 0..) |*row, bits| {
        var shuf: [16]u8 = @splat(0x80);
        var rank: usize = 0;
        for (0..2) |lane| {
            if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
                for (0..8) |k| shuf[8 * rank + k] = @intCast(8 * lane + k);
                rank += 1;
            }
        }
        row.* = shuf;
    }
    break :blk table;
};

// Store-oriented 2-lane 64-bit controls: count == 1 duplicates the selected
// lane into both halves so two 8-byte stores at dst+0 and dst+(count-1) write
// strictly dst[0..count] without a count branch or VPMASKMOVQ.
pub const qword2_store_controls: [4]Bytes16 align(64) = blk: {
    var table: [4]Bytes16 = undefined;
    for (&table, 0..) |*row, bits| {
        const slots: [2]u8 = switch (bits) {
            0 => .{ 0, 0 },
            1 => .{ 0, 0 },
            2 => .{ 1, 1 },
            3 => .{ 0, 1 },
            else => unreachable,
        };
        var shuf: [16]u8 = undefined;
        for (slots, 0..) |src, dst_lane| {
            for (0..8) |k| shuf[8 * dst_lane + k] = 8 * src + @as(u8, @intCast(k));
        }
        row.* = shuf;
    }
    break :blk table;
};

pub inline fn compress(comptime T: type, comptime lanes: usize, value: @Vector(lanes, T), bits: u8) @Vector(lanes, T) {
    if (comptime lanes == 8) return compressDwords(T, value, bits);
    if (comptime lanes == 4) return @bitCast(avx2.shuffleBytes128(@bitCast(value), dword4_shuf[@as(u4, @truncate(bits))]));
    return @bitCast(avx2.shuffleBytes128(@bitCast(value), qword2_compress_controls[@as(u2, @truncate(bits))]));
}

pub inline fn store(comptime T: type, comptime lanes: usize, dst: []T, value: @Vector(lanes, T), bits: u8) usize {
    if (comptime lanes == 8) return storeDwords(T, dst, value, bits);
    if (comptime lanes == 4) return storeDwords4(T, dst, value, @truncate(bits));
    return storeQwords2(T, dst, value, @truncate(bits));
}

inline fn storeDwords4(comptime T: type, dst: []T, value: @Vector(4, T), bits: u4) usize {
    const idx: u32 = bits;
    const count: usize = @popCount(idx);
    std.debug.assert(dst.len >= count);
    if (dst.len == 0) {
        @branchHint(.unlikely);
        return 0;
    }
    const packed_values: Dwords4 = @bitCast(avx2.shuffleBytes128(@bitCast(value), dword4_shuf[idx]));
    avx2.maskstoreDwords128(@ptrCast(dst.ptr), dword4_masks[idx], packed_values);
    return count;
}

inline fn storeQwords2(comptime T: type, dst: []T, value: @Vector(2, T), bits: u2) usize {
    const idx: u32 = bits;
    if (idx == 0) {
        @branchHint(.unlikely);
        return 0;
    }
    const count: usize = @popCount(idx);
    std.debug.assert(dst.len >= count);
    const packed_values: @Vector(2, f64) = @bitCast(avx2.shuffleBytes128(@bitCast(value), qword2_store_controls[idx]));
    @as(*align(@alignOf(T)) f64, @ptrCast(dst.ptr)).* = packed_values[0];
    @as(*align(@alignOf(T)) f64, @ptrCast(dst.ptr + (count - 1))).* = packed_values[1];
    return count;
}

inline fn dwordControl(bits: u8) Dwords {
    // The low three bits select the source lane. The sign bit marks
    // positions in the written prefix, including for the masked store.
    const bytes_signed: @Vector(8, i8) = @bitCast(dword_controls[bits]);
    return bytes_signed;
}

pub inline fn compressDwords(comptime T: type, value: @Vector(8, T), bits: u8) @Vector(8, T) {
    const control = dword_controls_wide[bits];
    const packed_values = permuteDwords(@bitCast(value), control);
    return @bitCast(packed_values & (control >> @as(Dwords, @splat(31))));
}

pub inline fn storeDwords(comptime T: type, dst: []T, value: @Vector(8, T), bits: u8) usize {
    const count: usize = @popCount(bits);
    std.debug.assert(dst.len >= count);
    if (dst.len == 0) return 0;
    const control = dwordControl(bits);
    const packed_values = permuteDwords(@bitCast(value), control);
    @extern(*const fn ([*]T, Dwords, Dwords) callconv(.c) void, .{
        .name = "llvm.x86.avx2.maskstore.d.256",
    })(dst.ptr, control, packed_values);
    return count;
}
