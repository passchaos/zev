const std = @import("std");
const builtin = @import("builtin");
const avx2 = @import("../intrinsics/x86_avx2.zig");
const compact_bytes = @import("compact_bytes.zig");

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    return (lanes == 8 or lanes == 16 or lanes == 32) and (T == u8 or T == i8) and
        builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
        std.Target.x86.featureSetHasAll(builtin.cpu.features, &.{ .avx2, .popcnt });
}

// Overlap the two loads and repeat them so every lane contains an input byte.
pub inline fn loadShort(comptime T: type, comptime width: usize, src: []const T) @Vector(16, T) {
    const bytes = std.mem.sliceAsBytes(src);
    const Word = @Int(.unsigned, 8 * width);
    const words: @Vector(2, Word) = .{
        std.mem.readInt(Word, bytes[0..width], .little),
        std.mem.readInt(Word, bytes[bytes.len - width ..][0..width], .little),
    };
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

    var groups: [lanes / 8]u8 = undefined;
    var indices: [lanes / 8]u64 = undefined;
    inline for (&groups, &indices, 0..) |*group_bits, *permutation, group| {
        group_bits.* = @truncate(bits >> (group * 8));
        // PSHUFB indexes within each 16-byte lane.
        permutation.* = compact_bytes.permutations[group_bits.*] | (if (group % 2 == 0) 0 else 0x0808080808080808);
    }
    const compacted: [lanes / 8]u64 = @bitCast(shuffleBytes(lanes, @bitCast(values), @bitCast(indices)));
    const bytes = std.mem.sliceAsBytes(dst);
    var written: usize = 0;
    inline for (groups, compacted, 0..) |group_bits, word, group| {
        const remaining = count - written;
        const group_count: usize = if (group == groups.len - 1) remaining else @popCount(group_bits);
        const tail = bytes[written..];
        if (remaining >= 8) {
            // Later groups replace unused bytes within the final prefix.
            std.mem.writeInt(u64, tail[0..8], word, .little);
        } else {
            compact_bytes.storeHalf(tail[0..group_count], word);
        }
        written += group_count;
    }
    return count;
}

// Write exactly the prefix described by dst from the selected lanes.
pub inline fn storeSelected8(comptime T: type, dst: []T, control: u64, values: @Vector(8, T)) void {
    const packed_bytes = shuffleBytes(8, @bitCast(values), @bitCast(control));
    compact_bytes.storeHalf(std.mem.sliceAsBytes(dst), @bitCast(packed_bytes));
}

pub inline fn maskBits(comptime lanes: usize, selected: @Vector(lanes, bool)) u32 {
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

inline fn shuffleBytes(comptime lanes: usize, values: @Vector(lanes, u8), indices: @Vector(lanes, u8)) @Vector(lanes, u8) {
    if (lanes == 32) return avx2.shuffleBytes(values, indices);
    if (lanes == 16) return avx2.shuffleBytes128(values, indices);
    const low = [8]i32{ 0, 1, 2, 3, 4, 5, 6, 7 };
    const extend = low ++ ([_]i32{undefined} ** 8);
    const result = avx2.shuffleBytes128(@shuffle(u8, values, undefined, extend), @shuffle(u8, indices, undefined, extend));
    return @shuffle(u8, result, undefined, low);
}
