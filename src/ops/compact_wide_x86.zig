const std = @import("std");
const bytes = @import("compact_bytes.zig");
const compact_x86 = @import("compact_x86.zig");
const permuteDwords = @import("../intrinsics/x86_avx2.zig").permuteDwords;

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
