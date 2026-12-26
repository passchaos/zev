//! Hetu lexical mean contract, independent of checkpoint parsing: rows are BF16,
//! each column accumulates tokens in order in f64, then rounds to BF16 nearest even.
const z = @import("zev");

pub fn lexicalMeans(weights: []const u16, tokens: []const u32, width: usize, output: []f32) usize {
    if (width == 1) return @import("lexical_scalar.zig").compute(weights, tokens, output);
    return @import("lexical_ordered.zig").compute(weights, tokens, width, output);
}

pub fn fixed8(weights: []const u16, tokens: []const u32, width: usize, output: []f32) usize {
    return compute(.{ .fixed = 8 }, weights, tokens, width, output);
}

pub fn compute(comptime width_kind: z.Width, weights: []const u16, tokens: []const u32, width: usize, output: []f32) usize {
    @setFloatMode(.strict);
    if (width == 0 or tokens.len == 0 or weights.len % width != 0 or output.len < width) return 0;
    const rows: usize = weights.len / width;
    const D = z.Block(f64, width_kind);
    const Words = D.rebind(u16);
    const Float = D.rebind(f32);
    const Bits = D.rebind(u32);
    const count: D.V = @splat(@floatFromInt(tokens.len));
    var chunks = D.chunks(width);
    while (chunks.full()) |chunk| {
        var total = D.splat(0);
        for (tokens) |token| {
            if (@as(usize, token) >= rows) return 0;
            const row = weights[@as(usize, token) * width + chunk.offset ..];
            const words = Words.load(row);
            const bits: Bits.V = @as(Bits.V, @intCast(words)) << @as(@Vector(D.N, u5), @splat(16));
            const values: Float.V = @bitCast(bits);
            total += @as(D.V, @floatCast(values));
        }
        const mean: Float.V = @floatCast(total / count);
        const bits: Bits.V = @bitCast(mean);
        const rounded = (bits +% Bits.splat(0x7fff) +% ((bits >> @as(@Vector(D.N, u5), @splat(16))) & Bits.splat(1))) & Bits.splat(0xffff0000);
        Float.store(output[chunk.offset..], @bitCast(rounded));
    }
    if (chunks.tail()) |tail| {
        var total = D.splat(0);
        const word_tail: Words.Tail = .{ .offset = tail.offset, .len = tail.len };
        for (tokens) |token| {
            if (@as(usize, token) >= rows) return 0;
            const row = weights[@as(usize, token) * width ..];
            const words = word_tail.loadOr(row, 0);
            const bits: Bits.V = @as(Bits.V, @intCast(words)) << @as(@Vector(D.N, u5), @splat(16));
            total += @as(D.V, @floatCast(@as(Float.V, @bitCast(bits))));
        }
        const mean: Float.V = @floatCast(total / count);
        const bits: Bits.V = @bitCast(mean);
        const rounded = (bits +% Bits.splat(0x7fff) +% ((bits >> @as(@Vector(D.N, u5), @splat(16))) & Bits.splat(1))) & Bits.splat(0xffff0000);
        const float_tail: Float.Tail = .{ .offset = tail.offset, .len = tail.len };
        float_tail.store(output, @bitCast(rounded));
    }
    return width;
}
