const std = @import("std");
const compact_word = @import("compact_word_x86.zig");
const avx2 = @import("../intrinsics/x86_avx2.zig");

const Bytes16 = @Vector(16, u8);
const Bytes32 = @Vector(32, u8);
const Dwords4 = @Vector(4, i32);

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    return compact_word.supported(T, lanes);
}

// Direct 16-byte VPSHUFB controls for 8-lane 16-bit register expand.
// Active lanes map to their compacted word rank 0..7; inactive bytes carry 0x80.
pub const expand8_controls: [256]Bytes16 align(64) = blk: {
    @setEvalBranchQuota(20_000);
    var table: [256]Bytes16 = undefined;
    for (&table, 0..) |*row, bits| {
        var bytes: [16]u8 = @splat(0x80);
        var rank: usize = 0;
        for (0..8) |lane| {
            if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
                bytes[2 * lane] = @intCast(2 * rank);
                bytes[2 * lane + 1] = @intCast(2 * rank + 1);
                rank += 1;
            }
        }
        row.* = bytes;
    }
    break :blk table;
};

// Suffix-aligned 16-byte VPSHUFB controls where the popcount(bits) source
// words occupy the top words [8 - count .. 8) of the 16-byte window.
pub const expand8_suffix_controls: [256]Bytes16 align(64) = blk: {
    @setEvalBranchQuota(20_000);
    var table: [256]Bytes16 = undefined;
    for (&table, 0..) |*row, bits| {
        var bytes: [16]u8 = @splat(0x80);
        const count: usize = @popCount(bits);
        var rank: usize = 8 - count;
        for (0..8) |lane| {
            if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
                bytes[2 * lane] = @intCast(2 * rank);
                bytes[2 * lane + 1] = @intCast(2 * rank + 1);
                rank += 1;
            }
        }
        row.* = bytes;
    }
    break :blk table;
};

// Combined 32-byte entry per 8-bit mask: 128-bit VPMASKMOVD dword mask and
// matching VPSHUFB control share one 64-byte cache line and one mask index.
const Load8Entry = struct {
    dword_mask: Dwords4,
    control: Bytes16,
};

const load8_table: [256]Load8Entry align(64) = blk: {
    @setEvalBranchQuota(20_000);
    var table: [256]Load8Entry = undefined;
    for (&table, 0..) |*entry, bits| {
        const count: usize = @popCount(bits);
        const dwords = count >> 1;
        var mask: [4]i32 = .{ 0, 0, 0, 0 };
        for (0..4) |d| {
            if (d < dwords) mask[d] = -1;
        }
        var bytes: [16]u8 = @splat(0x80);
        var rank: usize = 0;
        for (0..8) |lane| {
            if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
                const src_word: usize = if (rank + 1 == count) 7 else rank;
                bytes[2 * lane] = @intCast(2 * src_word);
                bytes[2 * lane + 1] = @intCast(2 * src_word + 1);
                rank += 1;
            }
        }
        entry.* = .{ .dword_mask = mask, .control = bytes };
    }
    break :blk table;
};

// Byte-index bias (2 * k) for shifting expand8_controls when count < 8 (k <= 7).
// Inactive 0x80 bytes stay >= 0x80 (0x80..0x8e) while active indices stay < 16.
const bias16: [8]Bytes16 align(64) = blk: {
    var table: [8]Bytes16 = undefined;
    for (&table, 0..) |*row, k| row.* = @splat(@intCast(2 * k));
    break :blk table;
};

inline fn shuffleFill8(comptime T: type, value: @Vector(8, T), control: Bytes16, fill: T) @Vector(8, T) {
    const shuf128 = if (@import("builtin").cpu.arch == .aarch64) @import("../intrinsics/aarch64.zig").tableLookup else avx2.shuffleBytes128;
    const splat: Bytes16 = @bitCast(@as(@Vector(8, T), @splat(fill)));
    return @bitCast(shuf128(@as(Bytes16, @bitCast(value)) ^ splat, control) ^ splat);
}

pub inline fn expandSuffix8(comptime T: type, value: @Vector(8, T), bits: u8, fill: T) @Vector(8, T) {
    return shuffleFill8(T, value, expand8_suffix_controls[bits], fill);
}

pub inline fn expand(comptime T: type, comptime lanes: usize, value: @Vector(lanes, T), bits: u16, fill: T) @Vector(lanes, T) {
    if (lanes == 8) return shuffleFill8(T, value, expand8_controls[@as(u8, @truncate(bits))], fill);
    return expand16(T, value, bits, fill);
}

inline fn expand16(comptime T: type, value: @Vector(16, T), bits_in: u16, fill: T) @Vector(16, T) {
    const bits = compact_word.scalarBits(u16, bits_in);
    const lo_bits: u8 = @truncate(bits);
    const hi_bits: u8 = @truncate(bits >> 8);
    const k: usize = @popCount(lo_bits);
    const splat: Bytes32 = @bitCast(@as(@Vector(16, T), @splat(fill)));
    const data = @as(Bytes32, @bitCast(value)) ^ splat;
    const aligned = avx2.shuffleBytes(data, compact_word.align_hi_controls[k]);
    const win_hi = std.simd.extract(aligned, 0, 16) | std.simd.extract(aligned, 16, 16);
    const out_lo = avx2.shuffleBytes128(std.simd.extract(data, 0, 16), expand8_controls[lo_bits]);
    const out_hi = avx2.shuffleBytes128(win_hi, expand8_controls[hi_bits]);
    return @bitCast(std.simd.join(out_lo, out_hi) ^ splat);
}

inline fn readShortWords8(comptime T: type, src: [*]const T, count: usize) Bytes16 {
    if (count >= 4) {
        const first: u64 = @as(*align(@alignOf(T)) const u64, @ptrCast(src)).*;
        if (count == 4) return @bitCast(@Vector(2, u64){ first, 0 });
        const last: u64 = @as(*align(@alignOf(T)) const u64, @ptrCast(src + (count - 4))).*;
        const shift: u6 = @intCast((8 - count) * 16);
        return @bitCast(@Vector(2, u64){ first, last >> shift });
    }
    if (count >= 2) {
        const first: u32 = @as(*align(@alignOf(T)) const u32, @ptrCast(src)).*;
        const last: u32 = @as(*align(@alignOf(T)) const u32, @ptrCast(src + (count - 2))).*;
        const hi: u64 = if (count == 3) @as(u64, last >> 16) << 32 else 0;
        return @bitCast(@Vector(2, u64){ @as(u64, first) | hi, 0 });
    }
    const word: u64 = @as(u16, @bitCast(src[0]));
    return @bitCast(@Vector(2, u64){ word, 0 });
}

fn loadPageEdge8(src: [*]const u16, bits: u8, fill: u16) @Vector(8, u16) {
    @branchHint(.cold);
    var dense: [8]u16 = @splat(0);
    const count: usize = @popCount(bits);
    inline for (0..7) |i| {
        if (i < count) dense[i] = src[i];
    }
    return shuffleFill8(u16, dense, expand8_controls[bits], fill);
}

pub inline fn load(comptime T: type, comptime lanes: usize, src: []const T, bits: u16, fill: T) @Vector(lanes, T) {
    if (lanes == 8) return load8(T, src, @truncate(bits), fill);
    return load16(T, src, bits, fill);
}

inline fn load8Mixed(comptime T: type, src: []const T, bits: u8, fill: T) @Vector(8, T) {
    const count: usize = @popCount(bits);
    if (std.debug.runtime_safety) _ = src[0..count];
    // Keep the 16-byte VPMASKMOVD window within the current 4 KiB page.
    // This avoids QEMU 8.2.2 page-edge faults and hardware fault-suppression assists.
    if ((@intFromPtr(src.ptr) & 4095) > 4096 - 16) {
        @branchHint(.cold);
        return @bitCast(@call(.never_inline, loadPageEdge8, .{ @as([*]const u16, @ptrCast(src.ptr)), bits, @as(u16, @bitCast(fill)) }));
    }
    const entry = load8_table[bits];
    const loaded = avx2.maskloadDwords128(@ptrCast(src.ptr), entry.dword_mask);
    var words: @Vector(8, T) = @bitCast(loaded);
    words[7] = src.ptr[count - 1];
    return shuffleFill8(T, words, entry.control, fill);
}

inline fn load8(comptime T: type, src: []const T, bits: u8, fill: T) @Vector(8, T) {
    if ((bits +% 1) <= 1) {
        @branchHint(.unlikely);
        return if (bits == 0) @splat(fill) else src[0..8].*;
    }
    return load8Mixed(T, src, bits, fill);
}

inline fn load16(comptime T: type, src: []const T, bits_in: u16, fill: T) @Vector(16, T) {
    const bits = compact_word.scalarBits(u16, bits_in);
    if (bits == 0) {
        @branchHint(.unlikely);
        return @splat(fill);
    }
    if (bits == 0xffff) {
        @branchHint(.unlikely);
        return src[0..16].*;
    }
    const count: usize = @popCount(bits);
    if (std.debug.runtime_safety) _ = src[0..count];
    const lo_bits: u8 = @truncate(bits);
    const hi_bits: u8 = @truncate(bits >> 8);
    const splat16: Bytes16 = @bitCast(@as(@Vector(8, T), @splat(fill)));
    const splat32: Bytes32 = @bitCast(@as(@Vector(16, T), @splat(fill)));
    if (count >= 8) {
        const first16: Bytes16 = @bitCast(@as(@Vector(8, T), src[0..8].*));
        const last16: Bytes16 = @bitCast(@as(@Vector(8, T), src[count - 8 ..][0..8].*));
        const out_lo = avx2.shuffleBytes128(first16 ^ splat16, expand8_controls[lo_bits]);
        const out_hi = avx2.shuffleBytes128(last16 ^ splat16, expand8_suffix_controls[hi_bits]);
        return @bitCast(std.simd.join(out_lo, out_hi) ^ splat32);
    }
    const k: usize = @popCount(lo_bits);
    const buf16 = readShortWords8(T, src.ptr, count) ^ splat16;
    const out_lo = avx2.shuffleBytes128(buf16, expand8_controls[lo_bits]);
    const out_hi = avx2.shuffleBytes128(buf16, expand8_controls[hi_bits] +% bias16[k]);
    return @bitCast(std.simd.join(out_lo, out_hi) ^ splat32);
}
