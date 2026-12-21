const std = @import("std");

pub const Error = error{ CorruptFrame, TruncatedFrame };

/// Reverse bit reader used by Zstandard Huffman and sequence bitstreams.
///
/// Zstandard terminates a reverse stream with a highest-set marker bit. Reads
/// consume payload bits from that marker toward byte zero and return them in
/// stream order. The implementation gathers at most nine adjacent bytes into a
/// little-endian reservoir, replacing the previous one-branch-per-bit loop.
pub const Reader = struct {
    bytes: []const u8,
    remaining_bits: usize,

    pub fn init(bitstream: []const u8) Error!Reader {
        if (bitstream.len == 0) return error.TruncatedFrame;
        const last = bitstream[bitstream.len - 1];
        if (last == 0) return error.CorruptFrame;
        const marker_bit: usize = 7 - @clz(last);
        return .{
            .bytes = bitstream,
            .remaining_bits = (bitstream.len - 1) * 8 + marker_bit,
        };
    }

    pub fn read(self: *Reader, bit_count: u8) Error!usize {
        if (bit_count == 0) return 0;
        if (bit_count > @bitSizeOf(usize)) return error.CorruptFrame;
        if (bit_count > self.remaining_bits) return error.TruncatedFrame;

        const end = self.remaining_bits;
        const start = end - bit_count;
        const first_byte = start >> 3;
        const last_byte = (end - 1) >> 3;
        const byte_count = last_byte + 1 - first_byte;
        const reservoir: u72 = switch (byte_count) {
            1 => self.bytes[first_byte],
            2 => std.mem.readInt(u16, self.bytes[first_byte..][0..2], .little),
            3...8 => blk: {
                var padded: [8]u8 = @splat(0);
                @memcpy(padded[0..byte_count], self.bytes[first_byte .. last_byte + 1]);
                break :blk std.mem.readInt(u64, &padded, .little);
            },
            9 => blk: {
                const low = std.mem.readInt(u64, self.bytes[first_byte..][0..8], .little);
                break :blk @as(u72, low) | (@as(u72, self.bytes[first_byte + 8]) << 64);
            },
            else => unreachable,
        };
        const shift: u7 = @intCast(start & 7);
        const mask: u72 = (@as(u72, 1) << @intCast(bit_count)) - 1;
        const little: usize = @intCast((reservoir >> shift) & mask);
        self.remaining_bits = start;
        // `little` already orders the selected range with the earliest reverse
        // stream bit in its most-significant selected position. Rebuilding the
        // same integer one bit at a time is redundant.
        return little;
    }

    /// Read a Zstd sequence field, whose width is bounded to 32 bits, from one
    /// 64-bit reservoir whenever enough bytes remain after the field start.
    /// The first few reverse reads can start too close to the physical end of
    /// the stream; those retain the generic exact-width gather to avoid any
    /// out-of-bounds over-read.
    pub inline fn readSequenceField(self: *Reader, bit_count: u8) Error!usize {
        if (bit_count == 0) return 0;
        if (bit_count > 32) return error.CorruptFrame;
        if (bit_count > self.remaining_bits) return error.TruncatedFrame;

        const start = self.remaining_bits - bit_count;
        const first_byte = start >> 3;
        if (self.bytes.len - first_byte < @sizeOf(u64)) {
            return self.read(bit_count);
        }
        const reservoir = std.mem.readInt(
            u64,
            self.bytes[first_byte..][0..@sizeOf(u64)],
            .little,
        );
        const mask = (@as(u64, 1) << @intCast(bit_count)) - 1;
        self.remaining_bits = start;
        return @intCast((reservoir >> @intCast(start & 7)) & mask);
    }

    /// Prove that a sequence's remaining fields can each use the 64-bit load
    /// path. The first non-empty field starts nearest the physical stream end,
    /// so requiring eight bytes after the current highest payload bit also
    /// proves every later field load.
    pub inline fn canReadSequenceFieldsWide(self: Reader, total_bits: u8) bool {
        if (total_bits > self.remaining_bits) return false;
        if (total_bits == 0) return true;
        const last_byte = (self.remaining_bits - 1) >> 3;
        return self.bytes.len - last_byte >= @sizeOf(u64);
    }

    /// Read one already-bounded sequence field through a 64-bit load. The
    /// caller must first prove the complete field group with
    /// `canReadSequenceFieldsWide`.
    pub inline fn readSequenceFieldWide(self: *Reader, bit_count: u8) usize {
        std.debug.assert(bit_count <= 32 and bit_count <= self.remaining_bits);
        if (bit_count == 0) return 0;
        const start = self.remaining_bits - bit_count;
        const first_byte = start >> 3;
        std.debug.assert(self.bytes.len - first_byte >= @sizeOf(u64));
        const reservoir = std.mem.readInt(
            u64,
            self.bytes[first_byte..][0..@sizeOf(u64)],
            .little,
        );
        const mask = (@as(u64, 1) << @intCast(bit_count)) - 1;
        self.remaining_bits = start;
        return @intCast((reservoir >> @intCast(start & 7)) & mask);
    }

    /// Return the next bits without advancing. The value uses the same stream
    /// order as `read`, so table decoders can index fixed-width prefixes and
    /// then consume the actual code length.
    pub fn peek(self: Reader, bit_count: u8) Error!usize {
        var copy = self;
        return copy.read(bit_count);
    }

    /// Fast non-advancing prefix extraction for Huffman lookup tables. Zstd's
    /// literal code width is at most 11 bits, so an unaligned prefix touches no
    /// more than three bytes and does not need the generic u72 gather loop.
    pub fn peekSmall(self: Reader, bit_count: u4) Error!usize {
        if (bit_count == 0) return 0;
        if (bit_count > self.remaining_bits) return error.TruncatedFrame;
        const end = self.remaining_bits;
        const start = end - bit_count;
        const first_byte = start >> 3;
        const last_byte = (end - 1) >> 3;
        const byte_count = last_byte + 1 - first_byte;
        const reservoir: u32 = switch (byte_count) {
            1 => self.bytes[first_byte],
            2 => std.mem.readInt(u16, self.bytes[first_byte..][0..2], .little),
            3 => @as(u32, std.mem.readInt(u16, self.bytes[first_byte..][0..2], .little)) |
                (@as(u32, self.bytes[first_byte + 2]) << 16),
            else => unreachable,
        };
        const mask = (@as(u32, 1) << bit_count) - 1;
        return @intCast((reservoir >> @intCast(start & 7)) & mask);
    }

    /// Return one full-width prefix for the four-stream Huffman bulk loop. The
    /// loop has already proven that `bit_count` bits remain, so this helper can
    /// select the 1/2/3-byte reservoir using only the start alignment: a field
    /// spans three bytes exactly when `alignment + width > 16`.
    pub fn peekBulkHuffman(self: Reader, bit_count: u4) usize {
        std.debug.assert(bit_count != 0 and bit_count <= self.remaining_bits);
        const start = self.remaining_bits - bit_count;
        const first_byte = start >> 3;
        const shift: u3 = @intCast(start & 7);
        const span_bits: u5 = @as(u5, shift) + bit_count;
        const reservoir: u32 = if (span_bits <= 8)
            self.bytes[first_byte]
        else if (span_bits <= 16)
            std.mem.readInt(u16, self.bytes[first_byte..][0..2], .little)
        else
            @as(u32, std.mem.readInt(u16, self.bytes[first_byte..][0..2], .little)) |
                (@as(u32, self.bytes[first_byte + 2]) << 16);
        return @intCast((reservoir >> shift) & ((@as(u32, 1) << bit_count) - 1));
    }

    /// Load up to two adjacent Huffman prefixes. The first prefix starts in the
    /// high bits, matching two consecutive reverse-stream reads.
    pub fn peekBulkHuffmanPair(self: Reader, bit_count: u4) u32 {
        std.debug.assert(bit_count != 0 and @as(usize, bit_count) * 2 <= self.remaining_bits);
        const total_bits: u5 = @as(u5, bit_count) * 2;
        const start = self.remaining_bits - total_bits;
        const first_byte = start >> 3;
        const last_byte = (self.remaining_bits - 1) >> 3;
        const byte_count = last_byte + 1 - first_byte;
        const shift: u3 = @intCast(start & 7);
        const reservoir: u32 = switch (byte_count) {
            1 => self.bytes[first_byte],
            2 => std.mem.readInt(u16, self.bytes[first_byte..][0..2], .little),
            3 => @as(u32, std.mem.readInt(u16, self.bytes[first_byte..][0..2], .little)) |
                (@as(u32, self.bytes[first_byte + 2]) << 16),
            4 => std.mem.readInt(u32, self.bytes[first_byte..][0..4], .little),
            else => unreachable,
        };
        return (reservoir >> shift) & ((@as(u32, 1) << total_bits) - 1);
    }

    /// Load five adjacent Huffman prefixes from one 64-bit reservoir. The
    /// earliest reverse-stream bit is returned at the high end of the selected
    /// range, so callers can decode variable-length symbols by advancing a
    /// logical bit offset without reloading input for every symbol.
    pub fn peekBulkHuffmanFive(self: Reader, bit_count: u4) u64 {
        std.debug.assert(bit_count != 0 and @as(usize, bit_count) * 5 <= self.remaining_bits);
        const total_bits: u6 = @as(u6, bit_count) * 5;
        const start = self.remaining_bits - total_bits;
        const first_byte = start >> 3;
        const shift: u3 = @intCast(start & 7);
        const available_bytes = self.bytes.len - first_byte;
        const reservoir = if (available_bytes >= @sizeOf(u64))
            std.mem.readInt(u64, self.bytes[first_byte..][0..@sizeOf(u64)], .little)
        else blk: {
            var padded: [8]u8 = @splat(0);
            @memcpy(padded[0..available_bytes], self.bytes[first_byte..]);
            break :blk std.mem.readInt(u64, &padded, .little);
        };
        return (reservoir >> shift) & ((@as(u64, 1) << total_bits) - 1);
    }

    /// Consume a code after a successful bulk Huffman lookup. The caller just
    /// proved that a full table width remains, and every valid code is no wider
    /// than that width, so this unchecked update removes a redundant bounds
    /// comparison from every decoded literal.
    pub inline fn skipBulkHuffman(self: *Reader, bit_count: u8) void {
        self.remaining_bits -= bit_count;
    }

    /// Consume a narrow field through the bounded prefix path. FSE sequence
    /// states stay below its three-byte bound and avoid the generic u72 gather.
    pub fn readSmall(self: *Reader, bit_count: u4) Error!usize {
        const value = try self.peekSmall(bit_count);
        try self.skip(bit_count);
        return value;
    }

    /// Read up to the currently available prefix for FSE streams whose state
    /// width is bounded to the small-reader range. The returned count lets the
    /// caller distinguish a clean final partial transition from truncation.
    pub inline fn readSmallAvailable(self: *Reader, bit_count: u4) Error!struct { value: usize, count: u4 } {
        const count: u4 = @intCast(@min(@as(usize, bit_count), self.remaining_bits));
        return .{
            .value = if (count == 0) 0 else try self.readSmall(count),
            .count = count,
        };
    }

    pub fn skip(self: *Reader, bit_count: u8) Error!void {
        if (bit_count > self.remaining_bits) return error.TruncatedFrame;
        self.remaining_bits -= bit_count;
    }

    pub fn available(self: Reader) usize {
        return self.remaining_bits;
    }

    pub fn expectEnd(self: Reader) Error!void {
        if (self.remaining_bits != 0) return error.CorruptFrame;
    }
};

fn readReference(reader: *Reader, bit_count: u8) Error!usize {
    if (bit_count == 0) return 0;
    if (bit_count > reader.remaining_bits) return error.TruncatedFrame;
    var value: usize = 0;
    var bit = reader.remaining_bits;
    while (bit > reader.remaining_bits - bit_count) {
        bit -= 1;
        const byte = reader.bytes[bit / 8];
        const bit_index: u3 = @intCast(bit & 7);
        value = (value << 1) | ((byte >> bit_index) & 1);
    }
    reader.remaining_bits -= bit_count;
    return value;
}

