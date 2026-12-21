const std = @import("std");
const builtin = @import("builtin");
const bit_reader = @import("../sequence/bit_reader.zig");

fn nonzeroTrailingZeros(value: u64) u7 {
    std.debug.assert(value != 0);
    if (comptime builtin.cpu.arch == .x86_64 and !std.Target.x86.featureSetHas(builtin.cpu.features, .bmi)) {
        return @intCast(asm ("bsfq %[value], %[result]"
            : [result] "=r" (-> u64),
            : [value] "r" (value),
            : .{ .flags = true }));
    }
    return @intCast(@ctz(value));
}

/// Persistent 64-bit reverse reservoir for the large four-stream Huffman loop.
///
/// The next stream bit is kept at the most-significant end of `bits`. A low
/// sentinel records the total shift since the last load, allowing one reload
/// after five symbols without recomputing byte indexes for every prefix. The
/// caller must keep each input stream separate; this type never reads before
/// that stream's first byte or beyond its last byte.
pub const Reservoir = struct {
    bytes: [*]const u8,
    byte_offset: usize,
    bits: u64,

    pub fn init(source_reader: bit_reader.Reader) ?Reservoir {
        const end_byte = (source_reader.remaining_bits + 7) >> 3;
        if (end_byte < @sizeOf(u64) or end_byte > source_reader.bytes.len) return null;
        const byte_offset = end_byte - @sizeOf(u64);
        const high_padding: u3 = @intCast(end_byte * 8 - source_reader.remaining_bits);
        const loaded = std.mem.readInt(
            u64,
            source_reader.bytes[byte_offset..][0..@sizeOf(u64)],
            .little,
        ) | 1;
        return .{
            .bytes = source_reader.bytes.ptr,
            .byte_offset = byte_offset,
            .bits = loaded << high_padding,
        };
    }

    /// A five-symbol batch consumes at most 55 bits. Seven preceding bytes are
    /// therefore enough to make its following reload unconditionally safe.
    pub inline fn canDecodeFive(self: Reservoir, width: u4) bool {
        std.debug.assert(width != 0);
        return self.byte_offset >= 7;
    }

    /// Eight symbols consume at most 56 bits when the complete tree is at most
    /// seven bits wide, leaving the low sentinel available for refill.
    pub inline fn canDecodeEight(self: Reservoir, width: u4) bool {
        std.debug.assert(width != 0 and width <= 7);
        return self.byte_offset >= 7;
    }

    /// Four wide X2 entries consume at most 56 bits when the lookup spans at
    /// most fourteen bits, matching the same seven-byte refill bound.
    pub inline fn canDecodeFourWide(self: Reservoir, width: u4) bool {
        std.debug.assert(width != 0 and width <= 14);
        return self.byte_offset >= 7;
    }

    pub inline fn peek(self: Reservoir, width: u4) usize {
        std.debug.assert(width != 0 and width <= self.remainingBits());
        return @intCast(self.bits >> @intCast(64 - @as(u7, width)));
    }

    pub inline fn consume(self: *Reservoir, bit_count: u8) void {
        std.debug.assert(bit_count != 0 and bit_count <= self.remainingBits());
        self.bits <<= @intCast(bit_count);
    }

    /// Refill after a bounded batch. `canDecodeFive()` guarantees this cannot
    /// cross the beginning of the stream for five codes of width at most 11.
    pub inline fn reload(self: *Reservoir) void {
        std.debug.assert(self.bits != 0);
        const shifted = nonzeroTrailingZeros(self.bits);
        const byte_count: usize = shifted >> 3;
        std.debug.assert(byte_count <= self.byte_offset);
        self.byte_offset -= byte_count;
        const loaded = std.mem.readInt(
            u64,
            self.bytes[self.byte_offset..][0..@sizeOf(u64)],
            .little,
        ) | 1;
        self.bits = loaded << @intCast(shifted & 7);
    }

    pub inline fn remainingBits(self: Reservoir) usize {
        std.debug.assert(self.bits != 0);
        return (self.byte_offset + @sizeOf(u64)) * 8 - nonzeroTrailingZeros(self.bits);
    }
};
