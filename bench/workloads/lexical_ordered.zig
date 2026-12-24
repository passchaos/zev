//! Ordered BF16 lexical mean entry for widths >= 2: validates geometry before
//! any output write, handles exact single-token integer expansion, and routes
//! multi-token requests to the 128-bit zero-interleave tiled kernel.
const z = @import("zev");
const tiles = @import("lexical_tiles.zig");

pub fn compute(weights: []const u16, tokens: []const u32, width: usize, output: []f32) usize {
    @setFloatMode(.strict);
    if (width == 0 or tokens.len == 0 or weights.len % width != 0 or output.len < width) return 0;
    for (tokens) |token| if (token >= weights.len / width) return 0;
    if (tokens.len == 1) {
        singleToken(weights[@as(usize, tokens[0]) * width ..][0..width], output);
        return width;
    }
    return tiles.computeValidated(weights, tokens, width, output);
}

// BF16 -> f32 -> f64, add to +0, divide by one, and round back to BF16
// preserve every input bit except negative zero and the signaling-NaN quiet bit.
fn singleToken(row: []const u16, output: []f32) void {
    const Words = z.Block(u16, .{ .fixed = 16 });
    var chunks = Words.chunks(row.len);
    while (chunks.full()) |chunk| storeSingle(Words, row[chunk.offset..], output[chunk.offset..]);
    if (chunks.tail()) |tail| {
        var offset = tail.offset;
        if (tail.len >= 8) {
            storeSingle(z.Block(u16, .{ .fixed = 8 }), row[offset..], output[offset..]);
            offset += 8;
        }
        for (offset..row.len) |column| {
            const word = row[column];
            const magnitude = word & 0x7fff;
            const normalized = if (magnitude == 0) @as(u16, 0) else if (magnitude > 0x7f80) word | 0x40 else word;
            output[column] = @bitCast(@as(u32, normalized) << 16);
        }
    }
}

inline fn storeSingle(comptime Words: type, row: []const u16, output: []f32) void {
    const Bits = Words.rebind(u32);
    const Float = Words.rebind(f32);
    const words = Words.load(row);
    const magnitude = words & Words.splat(0x7fff);
    const quiet = @select(u16, magnitude > Words.splat(0x7f80), words | Words.splat(0x40), words);
    const normalized = @select(u16, magnitude == Words.splat(0), Words.splat(0), quiet);
    const bits: Bits.V = @as(Bits.V, @intCast(normalized)) << @as(@Vector(Words.N, u5), @splat(16));
    Float.store(output, @bitCast(bits));
}
