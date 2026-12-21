const std = @import("std");
const huffman = @import("huffman");
pub const panic = std.debug.simple_panic;
export fn zev_huffman_base(weights: [*]const u8, weights_len: usize, streams: [*]const u8, streams_len: usize, lengths: [*]const u32, lengths_len: usize, output: [*]u8, output_len: usize) usize {
    return huffman.decode(weights[0..weights_len], streams[0..streams_len], lengths[0..lengths_len], output[0..output_len]);
}
