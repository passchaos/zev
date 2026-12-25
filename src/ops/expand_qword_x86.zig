const std = @import("std");
const avx2 = @import("../intrinsics/x86_avx2.zig");
const permuteDwords = avx2.permuteDwords;
const Bytes16 = @Vector(16, u8);
const Qwords2 = @Vector(2, i64);
const Dwords = @Vector(8, i32);
const Controls = @Vector(8, i8);
const Placement = enum { prefix, suffix };

// VPERMD moves both dwords of each qword as adjacent pairs.
// Direct 32-bit rows avoid a port-5 VPMOVSXBD before VPERMD; inactive lanes
// hold -1 so the sign bit also drives the VBLENDVPS fill mask.
fn rankTable(comptime placement: Placement) [16]Dwords {
    var table: [16]Dwords = undefined;
    for (&table, 0..) |*row, bits| {
        var rank: i32 = if (placement == .suffix) 4 - @as(i32, @intCast(@popCount(bits))) else 0;
        for (0..4) |lane| {
            const selected = bits & (@as(usize, 1) << @intCast(lane)) != 0;
            const low: i32 = if (selected) rank * 2 else -1;
            row[2 * lane] = low;
            row[2 * lane + 1] = if (selected) low + 1 else -1;
            rank += @intFromBool(selected);
        }
    }
    return table;
}

fn loadRankTable() [16]Controls {
    var table: [16]Controls = undefined;
    for (&table, 0..) |*row, bits| {
        var rank: i8 = 0;
        for (0..4) |lane| {
            const selected = bits & (@as(usize, 1) << @intCast(lane)) != 0;
            const low: i8 = if (selected) rank * 2 else 6;
            row[2 * lane] = low;
            row[2 * lane + 1] = low + 1;
            rank += @intFromBool(selected);
        }
    }
    return table;
}

const register_controls: [16]Dwords align(64) = rankTable(.prefix);
const load_controls = loadRankTable();
const suffix_controls: [16]Dwords align(64) = rankTable(.suffix);

inline fn permuteFill(comptime T: type, value: @Vector(4, T), control: Dwords, fill: T) @Vector(4, T) {
    const values = permuteDwords(@bitCast(value), control);
    const fills: Dwords = @bitCast(@as(@Vector(4, T), @splat(fill)));
    const fill_mask = control >> @as(@Vector(8, u5), @splat(31));
    return @bitCast((values & ~fill_mask) | (fills & fill_mask));
}

pub inline fn expand(comptime T: type, value: @Vector(4, T), bits: u4, fill: T) @Vector(4, T) {
    return permuteFill(T, value, register_controls[bits], fill);
}

pub inline fn expandSuffix(comptime T: type, value: @Vector(4, T), bits: u4, fill: T) @Vector(4, T) {
    return permuteFill(T, value, suffix_controls[bits], fill);
}

pub inline fn load(comptime T: type, src: []const T, bits: u4, fill: T) @Vector(4, T) {
    if (bits == 0) return @splat(fill);
    if (bits == 15) return src[0..4].*;
    const count: usize = @popCount(bits);
    const prefix = src[0..count];
    // For lengths 1 through 3 the first count lanes are in order. Lane
    // three supplies the fill from the same permutation as the source.
    const values: @Vector(4, T) = .{ prefix[0], prefix[count / 2], prefix[count - 1], fill };
    const control: Dwords = load_controls[bits];
    return @bitCast(permuteDwords(@bitCast(values), control));
}

// Direct 64-byte (single cache line) VPSHUFB controls for 2-lane 64-bit expand.
pub const expand2_controls: [4]Bytes16 align(64) = blk: {
    var table: [4]Bytes16 = undefined;
    for (&table, 0..) |*row, bits| {
        var control: [16]u8 = @splat(0x80);
        var rank: usize = 0;
        for (0..2) |lane| {
            if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
                for (0..8) |k| control[8 * lane + k] = @intCast(8 * rank + k);
                rank += 1;
            }
        }
        row.* = control;
    }
    break :blk table;
};

const expand2_masks: [4]Qwords2 align(64) = .{
    .{ 0, 0 },
    .{ -1, 0 },
    .{ -1, 0 },
    .{ -1, -1 },
};

inline fn shuffleFill2(comptime T: type, data: Bytes16, control: Bytes16, fill: T) @Vector(2, T) {
    const splat: Bytes16 = @bitCast(@as(@Vector(2, T), @splat(fill)));
    return @bitCast(avx2.shuffleBytes128(data ^ splat, control) ^ splat);
}

pub inline fn expand2(comptime T: type, value: @Vector(2, T), bits: u2, fill: T) @Vector(2, T) {
    return shuffleFill2(T, @bitCast(value), expand2_controls[bits], fill);
}

fn load2PageEdge(src: [*]const u64, bits: u2, fill: u64) @Vector(2, u64) {
    @branchHint(.cold);
    var dense: [2]u64 = @splat(0);
    const count: usize = @popCount(bits);
    inline for (0..2) |i| {
        if (i < count) dense[i] = src[i];
    }
    return shuffleFill2(u64, @bitCast(dense), expand2_controls[bits], fill);
}

pub inline fn load2(comptime T: type, src: []const T, bits: u2, fill: T) @Vector(2, T) {
    const idx: u32 = bits;
    if (idx == 0) {
        @branchHint(.unlikely);
        return @splat(fill);
    }
    if (std.debug.runtime_safety) _ = src[0..@popCount(idx)];
    // Keep the 16-byte VPMASKMOVQ window within the current 4 KiB page.
    // This avoids QEMU 8.2.2 page-edge faults and hardware fault-suppression assists.
    if ((@intFromPtr(src.ptr) & 4095) > 4096 - 16) {
        @branchHint(.cold);
        return @bitCast(@call(.never_inline, load2PageEdge, .{ @as([*]const u64, @ptrCast(src.ptr)), bits, @as(u64, @bitCast(fill)) }));
    }
    const loaded: Bytes16 = @bitCast(avx2.maskloadQwords128(@ptrCast(src.ptr), expand2_masks[idx]));
    return shuffleFill2(T, loaded, expand2_controls[idx], fill);
}
