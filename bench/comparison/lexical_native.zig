const std = @import("std");
const lexical = @import("lexical");
const bank = @import("lexical_bank.zig");
pub const panic = std.debug.simple_panic;

/// Host-only object; allows the same kernel to inline into the timed loop.
export fn zev_native_means_batch(words: [*]const u16, words_len: usize, tokens: [*]const u32, token_len: usize, width: usize, output: [*]f32, output_len: usize, iterations: usize) usize {
    return batch(lexical.lexicalMeans, words[0..words_len], tokens[0..token_len], width, output[0..output_len], iterations);
}

export fn zev_native_fixed8_means_batch(words: [*]const u16, words_len: usize, tokens: [*]const u32, token_len: usize, width: usize, output: [*]f32, output_len: usize, iterations: usize) usize {
    return batch(lexical.fixed8, words[0..words_len], tokens[0..token_len], width, output[0..output_len], iterations);
}

inline fn batch(comptime kernel: anytype, words: []const u16, tokens: []const u32, width: usize, output: []f32, iterations: usize) usize {
    var result: usize = 0;
    for (0..iterations) |_| {
        std.mem.doNotOptimizeAway(words.ptr);
        std.mem.doNotOptimizeAway(tokens.ptr);
        result +%= kernel(words, tokens, width, output);
        std.mem.doNotOptimizeAway(output.ptr);
    }
    return result;
}

export fn zev_native_means_trace(words: [*]const u16, words_len: usize, width: usize, options: [*]const bank.Option, count: usize, iterations: usize, fixed8: bool) usize {
    if (fixed8) return trace(lexical.fixed8, words[0..words_len], width, options[0..count], iterations);
    return trace(lexical.lexicalMeans, words[0..words_len], width, options[0..count], iterations);
}

inline fn trace(comptime kernel: anytype, words: []const u16, width: usize, options: []const bank.Option, iterations: usize) usize {
    var result: usize = 0;
    for (0..iterations) |_| for (options) |option| {
        result +%= batch(kernel, words, option.tokens[0..option.count], width, option.output[0..width], 1);
    };
    return result;
}
