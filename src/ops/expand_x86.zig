const std = @import("std");
const compact = @import("compact_x86.zig");
const tables = @import("compact_bytes.zig");

pub const supported = compact.supported;

// Invert the compact permutation: each selected destination asks for its rank.
// The inactive index keeps its high bit even after a group bias or a subtraction of 16.
const ranks: [256]u64 = blk: {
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

pub inline fn load(comptime T: type, comptime lanes: usize, src: []const T, bits: u32, fill: T) @Vector(lanes, T) {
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

pub inline fn expand(comptime T: type, comptime lanes: usize, value: @Vector(lanes, T), bits: u32, fill: T) @Vector(lanes, T) {
    if (lanes != 8 and bits == 0) return @splat(fill);
    if (lanes != 8 and bits == std.math.maxInt(@Int(.unsigned, lanes))) return value;
    var offsets: [lanes / 8]u8 = undefined;
    inline for (&offsets, 0..) |*offset, group| {
        const preceding: u32 = (@as(u32, 1) << (group * 8)) - 1;
        offset.* = @popCount(bits & preceding);
    }
    const control = indices(lanes, bits, offsets);
    if (lanes <= 16) return @bitCast(shuffleFill(lanes, @bitCast(value), control, @bitCast(fill)));
    const splat: @Vector(32, u8) = @splat(@as(u8, @bitCast(fill)));
    const data = @as(@Vector(32, u8), @bitCast(value)) ^ splat;
    const low = std.simd.extract(data, 0, 16);
    // VPSHUFB works in 16-byte halves. Select ranks 0..15 from the
    // duplicated low half and ranks 16..31 from the original high half.
    const a = compact.shuffleBytes(32, std.simd.join(low, low), control +| @as(@Vector(32, u8), @splat(0x70)));
    const b = compact.shuffleBytes(32, data, control -% @as(@Vector(32, u8), @splat(16)));
    return @bitCast((a | b) ^ splat);
}
