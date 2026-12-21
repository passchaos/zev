const std = @import("std");
const lexical = @import("lexical");
pub const panic = std.debug.simple_panic;

/// Host-only object; allows the same kernel to inline into the timed loop.
export fn zev_native_means_batch(words: [*]const u16, words_len: usize, tokens: [*]const u32, token_len: usize, width: usize, output: [*]f32, output_len: usize, iterations: usize) usize {
    var result: usize = 0;
    for (0..iterations) |_| {
        std.mem.doNotOptimizeAway(words);
        std.mem.doNotOptimizeAway(tokens);
        result +%= lexical.lexicalMeans(words[0..words_len], tokens[0..token_len], width, output[0..output_len]);
        std.mem.doNotOptimizeAway(output);
    }
    return result;
}
