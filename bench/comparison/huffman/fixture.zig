const std = @import("std");
pub const Tree = std.compress.zstd.Decompress.LiteralsSection.HuffmanTree;
pub const Fixture = struct {
    weights: []u8,
    streams: []u8,
    lengths: [4]u32,
    expected: []u8,

    pub fn deinit(self: Fixture, allocator: std.mem.Allocator) void {
        allocator.free(self.weights);
        allocator.free(self.streams);
        allocator.free(self.expected);
    }
};

pub fn tree(weights: []const u8) !Tree {
    var reader = std.Io.Reader.fixed(weights);
    var limit: std.Io.Limit = .limited(weights.len);
    const result = try Tree.decode(&reader, &limit);
    if (limit != .nothing) return error.TrailingTreeBytes;
    return result;
}

pub fn make(allocator: std.mem.Allocator, output_len: usize, wide: bool) !Fixture {
    const weights = try allocator.alloc(u8, if (wide) 65 else 3);
    errdefer allocator.free(weights);
    if (wide) {
        weights[0] = 254;
        @memset(weights[1..], 0x11);
        weights[64] = 0x10;
    } else @memcpy(weights, &[_]u8{ 130, 0x11, 0x20 });
    const decoded = try tree(weights);
    var codes: [256]struct { prefix: u16, bits: u4 } = undefined;
    for (decoded.nodes[0 .. @as(usize, decoded.symbol_count_minus_one) + 1]) |node|
        codes[node.symbol] = .{ .prefix = node.prefix, .bits = decoded.max_bit_count + 1 - node.weight };
    const expected = try allocator.alloc(u8, output_len);
    errdefer allocator.free(expected);
    for (expected, 0..) |*byte, i| byte.* = @intCast((i *% 73 +% 11) % (if (wide) @as(usize, 128) else 4));
    const segment = (output_len + 3) / 4;
    if (segment > output_len / 3) return error.InvalidFourStreamGeometry;
    var lengths: [4]u32 = undefined;
    var total: usize = 0;
    for (0..4) |index| {
        const start = segment * index;
        const end = if (index == 3) output_len else start + segment;
        var bits: usize = 0;
        for (expected[start..end]) |byte| bits += codes[byte].bits;
        lengths[index] = @intCast((bits + 8) / 8);
        total += lengths[index];
    }
    const streams = try allocator.alloc(u8, total);
    errdefer allocator.free(streams);
    @memset(streams, 0);
    var offset: usize = 0;
    for (0..4) |index| {
        const start = segment * index;
        const end = if (index == 3) output_len else start + segment;
        var remaining: usize = 0;
        for (expected[start..end]) |byte| remaining += codes[byte].bits;
        const stream = streams[offset..][0..lengths[index]];
        stream[remaining / 8] |= @as(u8, 1) << @as(u3, @intCast(remaining % 8));
        for (expected[start..end]) |byte| {
            const code = codes[byte];
            for (0..code.bits) |bit| {
                remaining -= 1;
                const value: u8 = @intCast((code.prefix >> @as(u4, @intCast(code.bits - 1 - bit))) & 1);
                stream[remaining / 8] |= value << @as(u3, @intCast(remaining % 8));
            }
        }
        offset += stream.len;
    }
    return .{ .weights = weights, .streams = streams, .lengths = lengths, .expected = expected };
}

/// Independent per-bit prefix decoder; never calls Vort's reader or x2 table.
pub fn oracle(weights: []const u8, streams: []const u8, lengths: [4]u32, output: []u8) !void {
    const decoded = try tree(weights);
    const segment = (output.len + 3) / 4;
    var offset: usize = 0;
    for (0..4) |index| {
        const bytes = streams[offset..][0..lengths[index]];
        if (bytes.len == 0 or bytes[bytes.len - 1] == 0) return error.InvalidMarker;
        var remaining = (bytes.len - 1) * 8 + 7 - @as(usize, @clz(bytes[bytes.len - 1]));
        const end = if (index == 3) output.len else segment * (index + 1);
        for (output[segment * index .. end]) |*byte| {
            var prefix: u16 = 0;
            var matched = false;
            for (1..@as(usize, decoded.max_bit_count) + 1) |depth| {
                if (remaining == 0) return error.Truncated;
                remaining -= 1;
                prefix = (prefix << 1) | ((bytes[remaining / 8] >> @as(u3, @intCast(remaining % 8))) & 1);
                for (decoded.nodes[0 .. @as(usize, decoded.symbol_count_minus_one) + 1]) |node| {
                    if (decoded.max_bit_count + 1 - node.weight == depth and node.prefix == prefix) {
                        byte.* = node.symbol;
                        matched = true;
                        break;
                    }
                }
                if (matched) break;
            }
            if (!matched) return error.InvalidCode;
        }
        if (remaining != 0) return error.TrailingBits;
        offset += bytes.len;
    }
}
