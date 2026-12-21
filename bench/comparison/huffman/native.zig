const std = @import("std");
const huffman = @import("huffman");
pub const panic = std.debug.simple_panic;
export fn zev_huffman_native_batch(weights: [*]const u8, weights_len: usize, streams: [*]const u8, streams_len: usize, lengths: [*]const u32, lengths_len: usize, output: [*]u8, output_len: usize, iterations: usize) usize {
    var result: usize = 0;
    for (0..iterations) |_| {
        std.mem.doNotOptimizeAway(weights);
        std.mem.doNotOptimizeAway(streams);
        result += huffman.decode(weights[0..weights_len], streams[0..streams_len], lengths[0..lengths_len], output[0..output_len]);
        std.mem.doNotOptimizeAway(output);
    }
    return result;
}
