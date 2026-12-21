//! Vort's real four-stream x2 decoder behind a portable slice boundary.
//! Weights use Zstd's canonical tree encoding; stream lengths are exact.
//! Input/output must not overlap. Invalid geometry rejects without writes;
//! corrupt encoded streams may leave a decoded prefix, as in the source codec.
const std = @import("std");
const decoder = @import("vort_huffman").decoder;
const abi = @import("vort_huffman").abi;

pub fn decode(weights: []const u8, streams: []const u8, lengths: []const u32, output: []u8) usize {
    if (lengths.len != 4 or streams.len > std.math.maxInt(usize) / 8 or output.len > std.math.maxInt(usize) - 3) return 0;
    const segment = (output.len + 3) / 4;
    if (segment > output.len / 3) return 0;
    var request: abi.Request = undefined;
    var offset: usize = 0;
    for (lengths, 0..) |size, i| {
        if (size == 0 or size > streams.len - offset) return 0;
        request.stream_ptrs[i] = streams[offset..].ptr;
        request.stream_lens[i] = size;
        offset += size;
    }
    if (offset != streams.len) return 0;
    var reader = std.Io.Reader.fixed(weights);
    var limit: std.Io.Limit = .limited(weights.len);
    const Tree = std.compress.zstd.Decompress.LiteralsSection.HuffmanTree;
    const tree = Tree.decode(&reader, &limit) catch return 0;
    if (limit != .nothing) return 0;
    if (tree.max_bit_count == 0 or tree.max_bit_count > 11) return 0;
    for (tree.nodes[0 .. @as(usize, tree.symbol_count_minus_one) + 1]) |node|
        if (node.weight == 0 or node.weight > tree.max_bit_count) return 0;
    request.tree = &tree;
    request.dest_ptr = output.ptr;
    request.dest_len = output.len;
    return if (decoder.decodeRequest(&request) == .success) output.len else 0;
}
