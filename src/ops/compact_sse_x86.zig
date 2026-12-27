const std = @import("std");
const builtin = @import("builtin");
const avx2 = @import("../intrinsics/x86_avx2.zig");
const compact_bytes = @import("compact_bytes.zig");
const compact_x86 = @import("compact_x86.zig");
const compact_word = @import("compact_word_x86.zig");
const compact_wide = @import("compact_wide_x86.zig");
const expand_x86 = @import("expand_x86.zig");
const expand_word = @import("expand_word_x86.zig");
const expand_qword = @import("expand_qword_x86.zig");

const Bytes16 = @Vector(16, u8);
const shuffleBytes128 = if (builtin.cpu.arch == .aarch64) @import("../intrinsics/aarch64.zig").tableLookup else avx2.shuffleBytes128;

const has_sse_compact = (builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
    std.Target.x86.featureSetHasAll(builtin.cpu.features, &.{ .ssse3, .popcnt }) and
    !std.Target.x86.featureSetHas(builtin.cpu.features, .avx2)) or
    (builtin.cpu.arch == .aarch64 and builtin.cpu.arch.endian() == .little and
    builtin.zig_backend == .stage2_llvm and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon));

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    if (!has_sse_compact) return false;
    return switch (T) {
        u8, i8 => lanes == 8 or lanes == 16,
        u16, i16 => lanes == 8,
        u32, i32, f32 => lanes == 4,
        u64, i64, f64 => lanes == 2,
        else => false,
    };
}

// Materialize bitcast vector predicates into one GPR once so LLVM does not
// duplicate movemask / packsswb sequences across zero-check, popcnt, and table lookup.
pub inline fn scalarBits(comptime U: type, bits: U) U {
    return asm (""
        : [out] "=r" (-> U),
        : [in] "0" (bits),
    );
}

// Store-oriented 4-lane 32-bit controls for exact overlapping prefix stores:
// - count >= 2: dwords 0..1 hold sel[0..2], dwords 2..3 hold sel[count-2..count]
// - count == 1: dword 0 holds sel[0]
const dword4_store_controls: [16]Bytes16 align(64) = blk: {
    var table: [16]Bytes16 = undefined;
    for (&table, 0..) |*row, bits| {
        var sel: [4]u8 = .{ 0, 0, 0, 0 };
        var count: usize = 0;
        for (0..4) |lane| {
            if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
                sel[count] = @intCast(lane);
                count += 1;
            }
        }
        const slots: [4]u8 = switch (count) {
            0 => .{ 0, 0, 0, 0 },
            1 => .{ sel[0], sel[0], sel[0], sel[0] },
            2 => .{ sel[0], sel[1], sel[0], sel[1] },
            3 => .{ sel[0], sel[1], sel[1], sel[2] },
            4 => .{ sel[0], sel[1], sel[2], sel[3] },
            else => unreachable,
        };
        var bytes: [16]u8 = undefined;
        for (slots, 0..) |src, dst_lane| {
            for (0..4) |k| bytes[4 * dst_lane + k] = 4 * src + @as(u8, @intCast(k));
        }
        row.* = bytes;
    }
    break :blk table;
};

// Direct 16-entry PSHUFB controls for exact overlapping 4-lane 32-bit expandLoad:
// - count >= 2 loads { src[0..2], src[count-2..count] } into dwords { 0, 1, 2, 3 };
//   for count == 3, rank 2 sits at dword 3 instead of dword 2.
// - count == 1 loads src[0] into dword 0.
const expand4_overlap_controls: [16]Bytes16 align(64) = blk: {
    var table: [16]Bytes16 = undefined;
    for (&table, 0..) |*row, bits| {
        const count: usize = @popCount(bits);
        var bytes: [16]u8 = @splat(0x80);
        var rank: usize = 0;
        for (0..4) |lane| {
            if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
                const src_dword: usize = if (count == 3 and rank == 2) 3 else rank;
                for (0..4) |k| bytes[4 * lane + k] = @intCast(4 * src_dword + k);
                rank += 1;
            }
        }
        row.* = bytes;
    }
    break :blk table;
};

// Direct 256-entry PSHUFB controls for exact overlapping 8-lane 16-bit expandLoad:
// - count >= 4 loads { src[0..4], src[count-4..count] } into words 0..7
// - count in 2..3 loads { src[0..2], src[count-2..count] } into words 0..3
// - count == 1 loads src[0] into word 0
const expand8_overlap_controls: [256]Bytes16 align(64) = blk: {
    @setEvalBranchQuota(20_000);
    var table: [256]Bytes16 = undefined;
    for (&table, 0..) |*row, bits| {
        const count: usize = @popCount(bits);
        var bytes: [16]u8 = @splat(0x80);
        var rank: usize = 0;
        for (0..8) |lane| {
            if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
                const src_word: usize = if (count >= 4)
                    (if (rank < 4) rank else 8 - count + rank)
                else if (count == 3)
                    (if (rank < 2) rank else 3)
                else
                    rank;
                bytes[2 * lane] = @intCast(2 * src_word);
                bytes[2 * lane + 1] = @intCast(2 * src_word + 1);
                rank += 1;
            }
        }
        row.* = bytes;
    }
    break :blk table;
};

// Extract the final 8 compacted bytes [count-8..count) directly from the
// two-half grouped vector (low half at 0..c_lo, high half at 8..8+c_hi) when
// count = c_lo + c_hi >= 8. Indexed by c_lo * 8 + (count - 8), which is
// strictly injective on 0 <= (count - 8) <= c_lo <= 8 (max index 72).
const tail8_grouped_controls: [73]Bytes16 align(64) = blk: {
    @setEvalBranchQuota(10_000);
    var table: [73]Bytes16 = @splat(@splat(0x80));
    for (0..9) |c_lo| {
        for (0..c_lo + 1) |s| {
            var bytes: [16]u8 = @splat(0x80);
            const lo_take = c_lo - s;
            for (0..lo_take) |i| bytes[i] = @intCast(s + i);
            for (0..8 - lo_take) |j| bytes[lo_take + j] = @intCast(8 + j);
            table[c_lo * 8 + s] = bytes;
        }
    }
    break :blk table;
};

// Suffix ranks shifted by +8 for high-half byte expandLoad when count >= 8.
// Active bytes land in [16 - popcnt(hi) .. 16); inactive bytes stay in [0xc8..0xd0].
const suffix_ranks_hi8: [256]u64 align(64) = blk: {
    @setEvalBranchQuota(20_000);
    var table: [256]u64 = undefined;
    for (expand_x86.suffix_ranks, &table) |sr, *entry| {
        const shifted = @as(@Vector(8, u8), @bitCast(sr)) +% @as(@Vector(8, u8), @splat(8));
        entry.* = @bitCast(shifted);
    }
    break :blk table;
};

inline fn shuffleFill16(comptime lanes: usize, comptime T: type, data: Bytes16, control: Bytes16, fill: T) @Vector(lanes, T) {
    const splat: Bytes16 = @bitCast(@as(@Vector(lanes, T), @splat(fill)));
    return @bitCast(shuffleBytes128(data ^ splat, control) ^ splat);
}

inline fn extendBytes8(value: @Vector(8, u8)) Bytes16 {
    const low = [8]i32{ 0, 1, 2, 3, 4, 5, 6, 7 };
    return @shuffle(u8, value, undefined, low ++ ([_]i32{undefined} ** 8));
}

inline fn extractBytes8(value: Bytes16) @Vector(8, u8) {
    return @shuffle(u8, value, undefined, [8]i32{ 0, 1, 2, 3, 4, 5, 6, 7 });
}

inline fn compressBytes16Raw(value: Bytes16, bits: u16) Bytes16 {
    const lo_bits: u8 = @truncate(bits);
    const hi_bits: u8 = @truncate(bits >> 8);
    const control: Bytes16 = @bitCast(@Vector(2, u64){
        compact_bytes.permutations[lo_bits],
        compact_x86.permutations_hi[hi_bits],
    });
    const grouped = shuffleBytes128(value, control);
    return shuffleBytes128(grouped, compact_x86.merge_16[@popCount(lo_bits)]);
}

inline fn registerIndices16(bits: u16) Bytes16 {
    const inactive = ~bits;
    const low: Bytes16 = @bitCast(expand_x86.register_groups[@as(u8, @truncate(inactive))]);
    const high: Bytes16 = @bitCast(@Vector(2, u64){ 0, expand_x86.register_groups[inactive >> 8][0] });
    return low +% high;
}

inline fn readSmall(src: [*]const u8, len: usize) u64 {
    if (len >= 4) {
        const first: u64 = @as(*align(1) const u32, @ptrCast(src)).*;
        const last: u64 = @as(*align(1) const u32, @ptrCast(src + (len - 4))).*;
        return first | (last << @intCast((len - 4) * 8));
    }
    const first: u32 = src[0];
    const second: u32 = src[len >> 1];
    const last: u32 = src[len - 1];
    return first | (second << 8) | (last << 16);
}

inline fn storeShort1To7(dst: [*]u8, n: usize, word: u64) void {
    if (n >= 4) {
        const offset: u6 = @intCast((n - 4) * 8);
        @as(*align(1) u32, @ptrCast(dst)).* = @truncate(word);
        @as(*align(1) u32, @ptrCast(dst + (n - 4))).* = @truncate(word >> offset);
    } else if (n >= 2) {
        const offset: u6 = @intCast((n - 2) * 8);
        @as(*align(1) u16, @ptrCast(dst)).* = @truncate(word);
        @as(*align(1) u16, @ptrCast(dst + (n - 2))).* = @truncate(word >> offset);
    } else {
        dst[0] = @truncate(word);
    }
}

/// Branchless, stack-free 128-bit SSSE3 + POPCNT register compaction with positive-zero suffix.
pub inline fn compress(comptime T: type, comptime lanes: usize, value: @Vector(lanes, T), bits_in: u16) @Vector(lanes, T) {
    if (comptime !supported(T, lanes)) @compileError("SSE compaction unsupported for target or block shape");
    if (comptime @sizeOf(T) == 8) {
        const idx: u32 = scalarBits(u32, @as(u2, @truncate(bits_in)));
        return @bitCast(shuffleBytes128(@bitCast(value), compact_wide.qword2_compress_controls[idx]));
    }
    if (comptime @sizeOf(T) == 4) {
        const idx: u32 = scalarBits(u32, @as(u4, @truncate(bits_in)));
        return @bitCast(shuffleBytes128(@bitCast(value), compact_wide.dword4_shuf[idx]));
    }
    if (comptime @sizeOf(T) == 2) {
        const idx: u32 = scalarBits(u32, @as(u8, @truncate(bits_in)));
        return @bitCast(shuffleBytes128(@bitCast(value), compact_word.compress8_controls[idx]));
    }
    if (comptime lanes == 8) {
        const idx: u32 = scalarBits(u32, @as(u8, @truncate(bits_in)));
        const control: Bytes16 = @bitCast(@Vector(2, u64){ compact_bytes.permutations[idx], 0 });
        return @bitCast(extractBytes8(shuffleBytes128(extendBytes8(@bitCast(value)), control)));
    }
    const bits: u16 = scalarBits(u16, bits_in);
    return @bitCast(compressBytes16Raw(@bitCast(value), bits));
}

/// Exact prefix compaction store writing strictly dst[0..count]. Never writes past
/// dst[count] and never dereferences dst.ptr when mask is empty.
pub inline fn store(comptime T: type, comptime lanes: usize, dst: []T, value: @Vector(lanes, T), bits_in: u16) usize {
    if (comptime !supported(T, lanes)) @compileError("SSE compressStore unsupported for target or block shape");
    if (comptime @sizeOf(T) == 8) {
        const idx: u32 = scalarBits(u32, @as(u2, @truncate(bits_in)));
        if (idx == 0) {
            @branchHint(.unlikely);
            return 0;
        }
        const count: usize = @popCount(idx);
        std.debug.assert(dst.len >= count);
        const packed_values: @Vector(2, f64) = @bitCast(shuffleBytes128(@bitCast(value), compact_wide.qword2_store_controls[idx]));
        @as(*align(@alignOf(T)) f64, @ptrCast(dst.ptr)).* = packed_values[0];
        @as(*align(@alignOf(T)) f64, @ptrCast(dst.ptr + (count - 1))).* = packed_values[1];
        return count;
    }
    if (comptime @sizeOf(T) == 4) {
        const idx: u32 = scalarBits(u32, @as(u4, @truncate(bits_in)));
        if (idx == 0) {
            @branchHint(.unlikely);
            return 0;
        }
        const count: usize = @popCount(idx);
        std.debug.assert(dst.len >= count);
        const packed_bytes = shuffleBytes128(@bitCast(value), dword4_store_controls[idx]);
        if (count >= 2) {
            const lanes64: @Vector(2, f64) = @bitCast(packed_bytes);
            @as(*align(@alignOf(T)) f64, @ptrCast(dst.ptr)).* = lanes64[0];
            @as(*align(@alignOf(T)) f64, @ptrCast(dst.ptr + (count - 2))).* = lanes64[1];
        } else {
            const lanes32: @Vector(4, f32) = @bitCast(packed_bytes);
            @as(*align(@alignOf(T)) f32, @ptrCast(dst.ptr)).* = lanes32[0];
        }
        return count;
    }
    if (comptime @sizeOf(T) == 2) {
        const idx: u32 = scalarBits(u32, @as(u8, @truncate(bits_in)));
        if (idx == 0) {
            @branchHint(.unlikely);
            return 0;
        }
        const count: usize = @popCount(idx);
        std.debug.assert(dst.len >= count);
        const packed_bytes = shuffleBytes128(@bitCast(value), compact_word.overlap_store8_controls[idx]);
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
    if (comptime lanes == 8) {
        const idx: u32 = scalarBits(u32, @as(u8, @truncate(bits_in)));
        if (idx == 0) {
            @branchHint(.unlikely);
            return 0;
        }
        const count: usize = @popCount(idx);
        std.debug.assert(dst.len >= count);
        const control: Bytes16 = @bitCast(@Vector(2, u64){ compact_bytes.permutations[idx], 0 });
        const packed_word: u64 = @as(@Vector(2, u64), @bitCast(shuffleBytes128(extendBytes8(@bitCast(value)), control)))[0];
        compact_bytes.storeHalf(std.mem.sliceAsBytes(dst[0..count]), packed_word);
        return count;
    }
    const idx: u32 = scalarBits(u32, bits_in);
    if (idx == 0) {
        @branchHint(.unlikely);
        return 0;
    }
    const count: usize = @popCount(idx);
    std.debug.assert(dst.len >= count);
    const lo_bits: u8 = @truncate(idx);
    const hi_bits: u8 = @truncate(idx >> 8);
    const control: Bytes16 = @bitCast(@Vector(2, u64){
        compact_bytes.permutations[lo_bits],
        compact_x86.permutations_hi[hi_bits],
    });
    const grouped = shuffleBytes128(@bitCast(value), control);
    const c_lo: usize = @popCount(lo_bits);
    const dst_bytes: [*]u8 = @ptrCast(dst.ptr);
    if (count >= 8) {
        const s = count - 8;
        const lo8 = @as(@Vector(2, f64), @bitCast(grouped))[0];
        const hi8 = @as(@Vector(2, f64), @bitCast(shuffleBytes128(grouped, tail8_grouped_controls[c_lo * 8 + s])))[0];
        @as(*align(1) f64, @ptrCast(dst_bytes)).* = lo8;
        @as(*align(1) f64, @ptrCast(dst_bytes + s)).* = hi8;
    } else {
        const merged = shuffleBytes128(grouped, compact_x86.merge_16[c_lo]);
        const word: u64 = @as(@Vector(2, u64), @bitCast(merged))[0];
        storeShort1To7(dst_bytes, count, word);
    }
    return count;
}

/// Branchless, stack-free 128-bit SSSE3 register expand preserving all bit patterns.
pub inline fn expand(comptime T: type, comptime lanes: usize, value: @Vector(lanes, T), bits_in: u16, fill: T) @Vector(lanes, T) {
    if (comptime !supported(T, lanes)) @compileError("SSE expand unsupported for target or block shape");
    if (comptime @sizeOf(T) == 8) {
        const idx: u32 = scalarBits(u32, @as(u2, @truncate(bits_in)));
        return shuffleFill16(2, T, @bitCast(value), expand_qword.expand2_controls[idx], fill);
    }
    if (comptime @sizeOf(T) == 4) {
        const idx: u32 = scalarBits(u32, @as(u4, @truncate(bits_in)));
        return shuffleFill16(4, T, @bitCast(value), expand_x86.expand4_controls[idx], fill);
    }
    if (comptime @sizeOf(T) == 2) {
        const idx: u32 = scalarBits(u32, @as(u8, @truncate(bits_in)));
        return shuffleFill16(8, T, @bitCast(value), expand_word.expand8_controls[idx], fill);
    }
    if (comptime lanes == 8) {
        const idx: u32 = scalarBits(u32, @as(u8, @truncate(bits_in)));
        const control: Bytes16 = @bitCast(@Vector(2, u64){ expand_x86.ranks[idx], 0 });
        const fill_u8: u8 = @bitCast(fill);
        return @bitCast(extractBytes8(shuffleFill16(16, u8, extendBytes8(@bitCast(value)), control, fill_u8)));
    }
    const bits: u16 = scalarBits(u16, bits_in);
    return shuffleFill16(16, T, @bitCast(value), registerIndices16(bits), fill);
}

/// Exact prefix expandLoad reading strictly src[0..count]. Never reads past
/// src[count] and never dereferences src.ptr when mask is empty.
pub inline fn load(comptime T: type, comptime lanes: usize, src: []const T, bits_in: u16, fill: T) @Vector(lanes, T) {
    if (comptime !supported(T, lanes)) @compileError("SSE expandLoad unsupported for target or block shape");
    if (comptime @sizeOf(T) == 8) {
        const idx: u32 = scalarBits(u32, @as(u2, @truncate(bits_in)));
        if (idx == 0) {
            @branchHint(.unlikely);
            return @splat(fill);
        }
        const count: usize = @popCount(idx);
        if (std.debug.runtime_safety) _ = src[0..count];
        const lo = @as(*align(@alignOf(T)) const f64, @ptrCast(src.ptr)).*;
        const hi = @as(*align(@alignOf(T)) const f64, @ptrCast(src.ptr + (count - 1))).*;
        return shuffleFill16(2, T, @bitCast(@Vector(2, f64){ lo, hi }), expand_qword.expand2_controls[idx], fill);
    }
    if (comptime @sizeOf(T) == 4) {
        const idx: u32 = scalarBits(u32, @as(u4, @truncate(bits_in)));
        if (idx == 0) {
            @branchHint(.unlikely);
            return @splat(fill);
        }
        const count: usize = @popCount(idx);
        if (std.debug.runtime_safety) _ = src[0..count];
        const loaded: Bytes16 = if (count >= 2) blk: {
            const lo = @as(*align(@alignOf(T)) const f64, @ptrCast(src.ptr)).*;
            const hi = @as(*align(@alignOf(T)) const f64, @ptrCast(src.ptr + (count - 2))).*;
            break :blk @bitCast(@Vector(2, f64){ lo, hi });
        } else blk: {
            const d0 = @as(*align(@alignOf(T)) const f32, @ptrCast(src.ptr)).*;
            break :blk @bitCast(@Vector(4, f32){ d0, 0, 0, 0 });
        };
        return shuffleFill16(4, T, loaded, expand4_overlap_controls[idx], fill);
    }
    if (comptime @sizeOf(T) == 2) {
        const idx: u32 = scalarBits(u32, @as(u8, @truncate(bits_in)));
        if (idx == 0) {
            @branchHint(.unlikely);
            return @splat(fill);
        }
        const count: usize = @popCount(idx);
        if (std.debug.runtime_safety) _ = src[0..count];
        const loaded: Bytes16 = if (count >= 4) blk: {
            const lo = @as(*align(@alignOf(T)) const f64, @ptrCast(src.ptr)).*;
            const hi = @as(*align(@alignOf(T)) const f64, @ptrCast(src.ptr + (count - 4))).*;
            break :blk @bitCast(@Vector(2, f64){ lo, hi });
        } else if (count >= 2) blk: {
            const lo = @as(*align(@alignOf(T)) const u32, @ptrCast(src.ptr)).*;
            const hi = @as(*align(@alignOf(T)) const u32, @ptrCast(src.ptr + (count - 2))).*;
            break :blk @bitCast(@Vector(4, u32){ lo, hi, 0, 0 });
        } else blk: {
            const w0: u16 = @bitCast(src.ptr[0]);
            break :blk @bitCast(@Vector(8, u16){ w0, 0, 0, 0, 0, 0, 0, 0 });
        };
        return shuffleFill16(8, T, loaded, expand8_overlap_controls[idx], fill);
    }
    if (comptime lanes == 8) {
        const idx: u32 = scalarBits(u32, @as(u8, @truncate(bits_in)));
        if (idx == 0) {
            @branchHint(.unlikely);
            return @splat(fill);
        }
        if (idx == 255) {
            @branchHint(.unlikely);
            return src[0..8].*;
        }
        const count: usize = @popCount(idx);
        const bytes = std.mem.sliceAsBytes(src[0..count]);
        const data: Bytes16 = @bitCast(@Vector(2, u64){ readSmall(bytes.ptr, count), 0 });
        const control: Bytes16 = @bitCast(@Vector(2, u64){ expand_x86.ranks[idx], 0 });
        const fill_u8: u8 = @bitCast(fill);
        return @bitCast(extractBytes8(shuffleFill16(16, u8, data, control, fill_u8)));
    }
    const idx: u32 = scalarBits(u32, bits_in);
    if (idx == 0) {
        @branchHint(.unlikely);
        return @splat(fill);
    }
    const count: usize = @popCount(idx);
    const bytes = std.mem.sliceAsBytes(src[0..count]);
    if (count >= 8) {
        const lo_bits: u8 = @truncate(idx);
        const hi_bits: u8 = @truncate(idx >> 8);
        const lo8 = @as(*align(1) const f64, @ptrCast(bytes.ptr)).*;
        const hi8 = @as(*align(1) const f64, @ptrCast(bytes.ptr + (count - 8))).*;
        const data: Bytes16 = @bitCast(@Vector(2, f64){ lo8, hi8 });
        const control: Bytes16 = @bitCast(@Vector(2, u64){
            expand_x86.ranks[lo_bits],
            suffix_ranks_hi8[hi_bits],
        });
        return shuffleFill16(16, T, data, control, fill);
    }
    const data: Bytes16 = @bitCast(@Vector(2, u64){ readSmall(bytes.ptr, count), 0 });
    return shuffleFill16(16, T, data, registerIndices16(@truncate(idx)), fill);
}
