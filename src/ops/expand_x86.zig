const std = @import("std");
const compact = @import("compact_x86.zig");
const tables = @import("compact_bytes.zig");
const qword = @import("expand_qword_x86.zig");
const expand_word = @import("expand_word_x86.zig");
const avx2 = @import("../intrinsics/x86_avx2.zig");
const permuteDwords = avx2.permuteDwords;
const maskloadDwords = avx2.maskloadDwords;
const Bytes16 = @Vector(16, u8);
const Dwords4 = @Vector(4, i32);
const Dwords = @Vector(8, i32);

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    const dwords = (lanes == 4 or lanes == 8) and (T == u32 or T == i32 or T == f32);
    const qwords = (lanes == 2 or lanes == 4) and (T == u64 or T == i64 or T == f64);
    return compact.supported(T, lanes) or expand_word.supported(T, lanes) or ((dwords or qwords) and compact.supported(u8, 8));
}

// Invert the compact permutation: each selected destination asks for its rank.
// The inactive index keeps its high bit even after a group bias or a subtraction of 16.
pub const ranks: [256]u64 = blk: {
    @setEvalBranchQuota(10_000);
    var table: [256]u64 = undefined;
    for (tables.permutations, &table) |perm, *entry| {
        const positions: [8]u8 = @bitCast(perm);
        var control: [8]u8 = @splat(0xc0);
        for (positions, 0..) |lane, rank| {
            if (lane == 255) break;
            control[lane] = @intCast(rank);
        }
        entry.* = @bitCast(control);
    }
    break :blk table;
};

pub const suffix_ranks: [256]@Vector(8, i8) = blk: {
    @setEvalBranchQuota(20_000);
    var table: [256]@Vector(8, i8) = undefined;
    for (ranks, &table, 0..) |local, *entry, bits| {
        const bias: i8 = 8 - @as(i8, @intCast(@popCount(bits)));
        entry.* = @as(@Vector(8, i8), @bitCast(local)) + @as(@Vector(8, i8), @splat(bias));
    }
    break :blk table;
};

// 16-byte suffix expand helper for u8/i8: low 8 bytes broadcast (8 - popcnt(hi))
// to shift suffix_ranks[lo] into [16 - c_hi - c_lo .. 16 - c_hi), while high 8
// bytes hold suffix_ranks[hi] + 8 directly in [16 - c_hi .. 16).
// Inactive bytes stay in [0xc0..0xd0], keeping MSB set for VPSHUFB zeroing.
const suffix_hi_groups: [256][2]u64 align(64) = blk: {
    @setEvalBranchQuota(20_000);
    var table: [256][2]u64 = undefined;
    for (suffix_ranks, &table, 0..) |sr, *entry, bits| {
        const bias_lo: u64 = 8 - @as(u64, @popCount(@as(u8, @intCast(bits))));
        const hi_vec = @as(@Vector(8, u8), @bitCast(sr)) +% @as(@Vector(8, u8), @splat(8));
        entry.* = .{ bias_lo * 0x0101_0101_0101_0101, @bitCast(hi_vec) };
    }
    break :blk table;
};

pub inline fn suffixControlBytes16(lo_bits: u8, hi_bits: u8) @Vector(16, u8) {
    const hi: @Vector(16, u8) = @bitCast(suffix_hi_groups[hi_bits]);
    const lo: @Vector(16, u8) = @bitCast(@Vector(2, u64){ @bitCast(suffix_ranks[lo_bits]), 0 });
    return hi +% lo;
}

pub inline fn expandSuffixBytes8(comptime T: type, value: @Vector(8, T), bits: u8, fill: T) @Vector(8, T) {
    const control: @Vector(8, u8) = @bitCast(suffix_ranks[bits]);
    return @bitCast(shuffleFill(8, @bitCast(value), control, @bitCast(fill)));
}

pub inline fn expandSuffixBytes16(comptime T: type, value: @Vector(16, T), lo_bits: u8, hi_bits: u8, fill: T) @Vector(16, T) {
    return @bitCast(shuffleFill(16, @bitCast(value), suffixControlBytes16(lo_bits, hi_bits), @bitCast(fill)));
}

// Each entry has eight local ranks followed by the offset for the next
// eight lanes. Indexing by inactive bits also matches the inverted mask
// produced by LLVM's unsigned byte comparison on AVX2.
pub const register_groups: [256][2]u64 align(16) = blk: {
    var groups: [256][2]u64 = undefined;
    for (ranks, 0..) |local, active| {
        const count: u64 = @popCount(@as(u8, @intCast(active)));
        groups[255 - active] = .{ local, count * 0x0101010101010101 };
    }
    break :blk groups;
};

inline fn registerIndices16(bits: u16) @Vector(16, u8) {
    const inactive = ~bits;
    const low: @Vector(16, u8) = @bitCast(register_groups[@as(u8, @truncate(inactive))]);
    const high: @Vector(16, u8) = @bitCast([2]u64{ 0, register_groups[inactive >> 8][0] });
    return low +% high;
}

inline fn indices(comptime lanes: usize, bits: u32, offsets: [lanes / 8]u8) @Vector(lanes, u8) {
    var words: [lanes / 8]u64 = undefined;
    inline for (&words, offsets, 0..) |*word, offset, group| {
        const mask: u8 = @truncate(bits >> (group * 8));
        // Every sum fits in a byte, so this broadcasts the bias without a carry between lanes.
        word.* = ranks[mask] + 0x0101010101010101 * @as(u64, offset);
    }
    return @bitCast(words);
}

inline fn readSmall(src: []const u8) u64 {
    if (src.len >= 4) {
        const first = std.mem.readInt(u32, src[0..4], .little);
        const last = std.mem.readInt(u32, src[src.len - 4 ..][0..4], .little);
        return first | (@as(u64, last) << @intCast((src.len - 4) * 8));
    }
    // For lengths 1..3 the first len bytes are in order. Duplicates beyond
    // that prefix are never selected by the rank table.
    const first: u32 = src[0];
    const second: u32 = src[src.len / 2];
    const last: u32 = src[src.len - 1];
    return first | (second << 8) | (last << 16);
}

inline fn readShort16(src: []const u8) @Vector(16, u8) {
    if (src.len < 8) return @bitCast(@Vector(2, u64){ readSmall(src), 0 });
    if (src.len == 8) return @bitCast(@Vector(2, u64){ std.mem.readInt(u64, src[0..8], .little), 0 });
    const first = std.mem.readInt(u64, src[0..8], .little);
    const last = std.mem.readInt(u64, src[src.len - 8 ..][0..8], .little);
    return @bitCast(@Vector(2, u64){ first, last >> @intCast((16 - src.len) * 8) });
}

inline fn shuffleFill(comptime lanes: usize, data: @Vector(lanes, u8), control: @Vector(lanes, u8), fill: u8) @Vector(lanes, u8) {
    const splat: @Vector(lanes, u8) = @splat(fill);
    return compact.shuffleBytes(lanes, data ^ splat, control) ^ splat;
}

// Single 2 KiB control table for 8-lane 32-bit exact prefix expandLoad.
// After VPMOVSXBD, bit 31 is the VPMASKMOVD load mask (set for lanes 0..count-1)
// and bits 2:0 are the VPERMD indices (source rank for active lanes, lane 7 for fill).
const dword_maskload_controls: [256]@Vector(8, i8) = blk: {
    @setEvalBranchQuota(20_000);
    var controls: [256]@Vector(8, i8) = undefined;
    for (&controls, 0..) |*row, bits| {
        const count: usize = @popCount(bits);
        var rank: u8 = 0;
        for (0..8) |lane| {
            const selected = (bits & (@as(usize, 1) << @intCast(lane))) != 0;
            const idx: u8 = if (selected) rank else 7;
            const load_bit: u8 = if (lane < count) 0x80 else 0x00;
            row[lane] = @bitCast(idx | load_bit);
            rank += @intFromBool(selected);
        }
    }
    break :blk controls;
};

const fill_lane7_mask: @Vector(8, bool) = .{ false, false, false, false, false, false, false, true };

fn loadDwordsPageEdge(src: [*]const i32, bits: u8, fill: i32) Dwords {
    @branchHint(.cold);
    var dense: [8]i32 = @splat(fill);
    const count: usize = @popCount(bits);
    inline for (0..7) |i| {
        if (i < count) dense[i] = src[i];
    }
    const control: Dwords = dword_maskload_controls[bits];
    return permuteDwords(@bitCast(dense), control);
}

inline fn loadDwordsMixed(comptime T: type, src: []const T, bits: u8, fill: T) @Vector(8, T) {
    if (std.debug.runtime_safety) _ = src[0..@popCount(bits)];
    // Keep the 32-byte VPMASKMOVD window within the current 4 KiB page.
    // This avoids QEMU 8.2.2 page-edge faults and hardware fault-suppression assists.
    if ((@intFromPtr(src.ptr) & 4095) > 4096 - 32) {
        @branchHint(.cold);
        return @bitCast(@call(.never_inline, loadDwordsPageEdge, .{ @as([*]const i32, @ptrCast(src.ptr)), bits, @as(i32, @bitCast(fill)) }));
    }
    const signed_control: Dwords = dword_maskload_controls[bits];
    // Use one signed byte-to-dword extension for both VPMASKMOVD and VPERMD.
    const control = asm (""
        : [control] "=x" (-> Dwords),
        : [value] "0" (signed_control),
    );
    const loaded = maskloadDwords(@ptrCast(src.ptr), control);
    const with_fill = @select(i32, fill_lane7_mask, @as(Dwords, @splat(@bitCast(fill))), loaded);
    return @bitCast(permuteDwords(with_fill, control));
}

inline fn loadDwords(comptime T: type, src: []const T, bits: u8, fill: T) @Vector(8, T) {
    return switch (bits) {
        0 => blk: {
            @branchHint(.unlikely);
            break :blk @splat(fill);
        },
        255 => blk: {
            @branchHint(.unlikely);
            break :blk src[0..8].*;
        },
        else => loadDwordsMixed(T, src, bits, fill),
    };
}

// Direct 256-byte (4 cache line) VPSHUFB controls for 4-lane 32-bit expand.
pub const expand4_controls: [16]Bytes16 align(64) = blk: {
    var table: [16]Bytes16 = undefined;
    for (&table, 0..) |*row, bits| {
        var control: [16]u8 = @splat(0x80);
        var rank: usize = 0;
        for (0..4) |lane| {
            if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
                for (0..4) |k| control[4 * lane + k] = @intCast(4 * rank + k);
                rank += 1;
            }
        }
        row.* = control;
    }
    break :blk table;
};

const expand4_masks: [16]Dwords4 align(64) = blk: {
    var table: [16]Dwords4 = undefined;
    for (&table, 0..) |*row, bits| {
        const count: usize = @popCount(bits);
        var mask: [4]i32 = .{ 0, 0, 0, 0 };
        for (0..4) |d| if (d < count) {
            mask[d] = -1;
        };
        row.* = mask;
    }
    break :blk table;
};

inline fn shuffleFill4(comptime T: type, data: Bytes16, control: Bytes16, fill: T) @Vector(4, T) {
    const splat: Bytes16 = @bitCast(@as(@Vector(4, T), @splat(fill)));
    return @bitCast(avx2.shuffleBytes128(data ^ splat, control) ^ splat);
}

fn loadDwords4PageEdge(src: [*]const u32, bits: u4, fill: u32) @Vector(4, u32) {
    @branchHint(.cold);
    var dense: [4]u32 = @splat(0);
    const count: usize = @popCount(bits);
    inline for (0..4) |i| {
        if (i < count) dense[i] = src[i];
    }
    return shuffleFill4(u32, @bitCast(dense), expand4_controls[bits], fill);
}

inline fn loadDwords4(comptime T: type, src: []const T, bits: u4, fill: T) @Vector(4, T) {
    const idx: u32 = bits;
    if (idx == 0) {
        @branchHint(.unlikely);
        return @splat(fill);
    }
    if (std.debug.runtime_safety) _ = src[0..@popCount(idx)];
    // Keep the 16-byte VPMASKMOVD window within the current 4 KiB page.
    // This avoids QEMU 8.2.2 page-edge faults and hardware fault-suppression assists.
    if ((@intFromPtr(src.ptr) & 4095) > 4096 - 16) {
        @branchHint(.cold);
        return @bitCast(@call(.never_inline, loadDwords4PageEdge, .{ @as([*]const u32, @ptrCast(src.ptr)), bits, @as(u32, @bitCast(fill)) }));
    }
    const loaded: Bytes16 = @bitCast(avx2.maskloadDwords128(@ptrCast(src.ptr), expand4_masks[idx]));
    return shuffleFill4(T, loaded, expand4_controls[idx], fill);
}

inline fn expandDwords4(comptime T: type, value: @Vector(4, T), bits: u4, fill: T) @Vector(4, T) {
    return shuffleFill4(T, @bitCast(value), expand4_controls[bits], fill);
}

pub inline fn load(comptime T: type, comptime lanes: usize, src: []const T, bits: u32, fill: T) @Vector(lanes, T) {
    if (@sizeOf(T) == 8) return if (lanes == 2) qword.load2(T, src, @truncate(bits), fill) else qword.load(T, src, @truncate(bits), fill);
    if (@sizeOf(T) == 4) return if (lanes == 4) loadDwords4(T, src, @truncate(bits), fill) else loadDwords(T, src, @truncate(bits), fill);
    if (@sizeOf(T) == 2) return expand_word.load(T, lanes, src, @truncate(bits), fill);
    if (bits == 0) return @splat(fill);
    if (bits == std.math.maxInt(@Int(.unsigned, lanes))) return src[0..lanes].*;
    const count = @popCount(bits);
    const bytes = std.mem.sliceAsBytes(src[0..count]);
    if (lanes == 8) {
        return @bitCast(shuffleFill(8, @bitCast(readSmall(bytes)), indices(8, bits, .{0}), @bitCast(fill)));
    }
    if (lanes == 16) {
        const data: @Vector(16, u8) = if (count >= 8)
            compact.loadPair(u8, 8, bytes[0..8], bytes[count - 8 ..][0..8])
        else
            @bitCast(@Vector(2, u64){ readSmall(bytes), 0 });
        const end: u8 = if (count >= 8) 16 else count;
        const control = indices(16, bits, .{ 0, end - @popCount(bits >> 8) });
        return @bitCast(shuffleFill(16, data, control, @bitCast(fill)));
    }
    // Each output half consumes at most 16 bytes. Its values fit in the head
    // or tail window, even when the windows overlap in the compact input.
    const data: @Vector(32, u8) = if (count >= 16) blk: {
        const first: @Vector(16, u8) = bytes[0..16].*;
        const last: @Vector(16, u8) = bytes[count - 16 ..][0..16].*;
        // Keep the tail load in an XMM register. QEMU 8.2 reads beyond the
        // 16-byte memory operand of VINSERTI128 when it ends at a page edge.
        const tail = asm (""
            : [loaded] "=x" (-> @Vector(16, u8)),
            : [value] "0" (last),
        );
        break :blk std.simd.join(first, tail);
    } else blk: {
        const first = readShort16(bytes);
        break :blk std.simd.join(first, first);
    };
    const end: u8 = @min(count, 16);
    const control = indices(32, bits, .{
        0,                           @popCount(@as(u8, @truncate(bits))),
        end - @popCount(bits >> 16), end - @popCount(bits >> 24),
    });
    return @bitCast(shuffleFill(32, data, control, @bitCast(fill)));
}

inline fn permuteFillDwords(comptime T: type, value: @Vector(8, T), rank_bytes: @Vector(8, i8), fill: T) @Vector(8, T) {
    const signed_control: Dwords = rank_bytes;
    // Use one signed byte-to-dword extension for both consumers.
    const control = asm (""
        : [control] "=x" (-> Dwords),
        : [value] "0" (signed_control),
    );
    const data: Dwords = @bitCast(value);
    const values = permuteDwords(data, control);
    const fill_lanes: Dwords = @splat(@bitCast(fill));
    return @bitCast(@select(i32, control < @as(Dwords, @splat(0)), fill_lanes, values));
}

// Direct 32-bit control rows avoid a port-5 VPMOVSXBD before VPERMD on register
// expand. Active lanes hold source ranks 0..7 and inactive lanes hold -1 so the
// sign bit also drives the VBLENDVPS fill mask without an inline-asm barrier.
const dword_register_controls: [256]Dwords align(64) = blk: {
    @setEvalBranchQuota(20_000);
    var table: [256]Dwords = undefined;
    for (&table, 0..) |*row, bits| {
        var rank: i32 = 0;
        for (0..8) |lane| {
            const selected = (bits & (@as(usize, 1) << @intCast(lane))) != 0;
            row[lane] = if (selected) rank else -1;
            rank += @intFromBool(selected);
        }
    }
    break :blk table;
};

inline fn expandDwords(comptime T: type, value: @Vector(8, T), bits: u8, fill: T) @Vector(8, T) {
    const control = dword_register_controls[bits];
    const permuted = permuteDwords(@bitCast(value), control);
    const fill_lanes: Dwords = @splat(@bitCast(fill));
    const fill_mask = control >> @as(@Vector(8, u5), @splat(31));
    return @bitCast((permuted & ~fill_mask) | (fill_lanes & fill_mask));
}

/// The packed values occupy the last @popCount(bits) lanes of value.
pub inline fn expandSuffix(comptime T: type, comptime lanes: usize, value: @Vector(lanes, T), bits: @Int(.unsigned, lanes), fill: T) @Vector(lanes, T) {
    if (@sizeOf(T) == 8) return qword.expandSuffix(T, value, bits, fill);
    return permuteFillDwords(T, value, suffix_ranks[bits], fill);
}

pub inline fn expand(comptime T: type, comptime lanes: usize, value: @Vector(lanes, T), bits: u32, fill: T) @Vector(lanes, T) {
    if (@sizeOf(T) == 8) return if (lanes == 2) qword.expand2(T, value, @truncate(bits), fill) else qword.expand(T, value, @truncate(bits), fill);
    if (@sizeOf(T) == 4) return if (lanes == 4) expandDwords4(T, value, @truncate(bits), fill) else expandDwords(T, value, @truncate(bits), fill);
    if (@sizeOf(T) == 2) return expand_word.expand(T, lanes, value, @truncate(bits), fill);
    if (lanes != 8 and bits == 0) return @splat(fill);
    if (lanes == 16)
        return @bitCast(shuffleFill(16, @bitCast(value), registerIndices16(@truncate(bits)), @bitCast(fill)));
    if (lanes == 8)
        return @bitCast(shuffleFill(8, @bitCast(value), indices(8, bits, .{0}), @bitCast(fill)));
    if (bits == std.math.maxInt(u32)) return value;
    const low_bits: u16 = @truncate(bits);
    const high_bits: u16 = @truncate(bits >> 16);
    const high_offset: @Vector(16, u8) = @splat(@popCount(low_bits));
    const control = std.simd.join(registerIndices16(low_bits), registerIndices16(high_bits) +% high_offset);
    const splat: @Vector(32, u8) = @splat(@as(u8, @bitCast(fill)));
    const data = @as(@Vector(32, u8), @bitCast(value)) ^ splat;
    const low = std.simd.extract(data, 0, 16);
    // VPSHUFB works in 16-byte halves. Select ranks 0..15 from the
    // duplicated low half and ranks 16..31 from the original high half.
    const a = compact.shuffleBytes(32, std.simd.join(low, low), control +| @as(@Vector(32, u8), @splat(0x70)));
    const b = compact.shuffleBytes(32, data, control -% @as(@Vector(32, u8), @splat(16)));
    return @bitCast((a | b) ^ splat);
}
