//! Independent, ordered scalar reference. Inputs and output must not overlap.
pub fn compute(words: []const u16, tokens: []const u32, width: usize, output: []f32) usize {
    @setFloatMode(.strict);
    if (width == 0 or tokens.len == 0 or words.len % width != 0 or output.len < width) return 0;
    for (tokens) |id| if (id >= words.len / width) return 0;
    for (0..width) |column| {
        var sum: f64 = 0;
        for (tokens) |id| {
            const bits: u32 = @as(u32, words[@as(usize, id) * width + column]) << 16;
            sum += @as(f32, @bitCast(bits));
        }
        const mean: f32 = @floatCast(sum / @as(f64, @floatFromInt(tokens.len)));
        const bits: u32 = @bitCast(mean);
        output[column] = @bitCast((bits +% 0x7fff +% ((bits >> 16) & 1)) & 0xffff0000);
    }
    return width;
}
