//! Ordered column tiles: one token-row address feeds four independent vectors.
//! Token order is unchanged inside each accumulator. Loads are element-aligned
//! and only full tiles/vectors are read; the residual columns are scalar.
const z = @import("zev");

pub fn compute(weights: []const u16, tokens: []const u32, width: usize, output: []f32) usize {
    @setFloatMode(.strict);
    if (width == 0 or tokens.len == 0 or weights.len % width != 0 or output.len < width) return 0;
    for (tokens) |token| if (token >= weights.len / width) return 0;
    if (tokens.len == 1) {
        singleToken(weights[@as(usize, tokens[0]) * width ..][0..width], output);
        return width;
    }
    const D = z.Block(f64, .{ .fixed = 8 });
    const groups = 4;
    const Words = D.rebind(u16);
    const Float = D.rebind(f32);
    const Bits = D.rebind(u32);
    const count: D.V = @splat(@floatFromInt(tokens.len));
    var offset: usize = 0;
    while (width - offset >= D.N * groups) : (offset += D.N * groups) {
        var totals: [groups]D.V = @splat(D.splat(0));
        for (tokens) |token| {
            const row = weights[@as(usize, token) * width + offset ..];
            inline for (0..groups) |g| {
                const words = Words.load(row[g * D.N ..]);
                const bits: Bits.V = @as(Bits.V, @intCast(words)) << @as(@Vector(D.N, u5), @splat(16));
                const values: Float.V = @bitCast(bits);
                totals[g] += @as(D.V, @floatCast(values));
            }
        }
        var maximum: Bits.V = @splat(0);
        inline for (0..groups) |g| {
            const mean: Float.V = @floatCast(totals[g] / count);
            const bits: Bits.V = @bitCast(mean);
            const rounded = (bits +% Bits.splat(0x7fff) +% ((bits >> @as(@Vector(D.N, u5), @splat(16))) & Bits.splat(1))) & Bits.splat(0xffff0000);
            Float.store(output[offset + g * D.N ..], @bitCast(rounded));
            maximum = @max(maximum, bits & Bits.splat(0x7fffffff));
        }
        if (@reduce(.Max, maximum) > 0x7f800000) repairColumns(weights, tokens, width, offset, D.N * groups, output);
    }
    var chunks = D.chunks(width - offset);
    while (chunks.full()) |chunk| {
        var total = D.splat(0);
        for (tokens) |token| {
            const row = weights[@as(usize, token) * width + offset + chunk.offset ..];
            const words = Words.load(row);
            const bits: Bits.V = @as(Bits.V, @intCast(words)) << @as(@Vector(D.N, u5), @splat(16));
            const values: Float.V = @bitCast(bits);
            total += @as(D.V, @floatCast(values));
        }
        const mean: Float.V = @floatCast(total / count);
        const bits: Bits.V = @bitCast(mean);
        const rounded = (bits +% Bits.splat(0x7fff) +% ((bits >> @as(@Vector(D.N, u5), @splat(16))) & Bits.splat(1))) & Bits.splat(0xffff0000);
        Float.store(output[offset + chunk.offset ..], @bitCast(rounded));
        // A single-vector tail only needs an any-NaN test, not an integer
        // maximum reduction (notably expensive on the SSE2 baseline).
        if (@reduce(.Or, (bits & Bits.splat(0x7fffffff)) > Bits.splat(0x7f800000))) repairColumns(weights, tokens, width, offset + chunk.offset, D.N, output);
    }
    if (chunks.tail()) |tail| {
        for (offset + tail.offset..width) |column| {
            var total: f64 = 0;
            for (tokens) |token| {
                const bits: u32 = @as(u32, weights[@as(usize, token) * width + column]) << 16;
                total += @as(f32, @bitCast(bits));
            }
            const mean: f32 = @floatCast(total / @as(f64, @floatFromInt(tokens.len)));
            const bits: u32 = @bitCast(mean);
            output[column] = @bitCast((bits +% 0x7fff +% ((bits >> 16) & 1)) & 0xffff0000);
            if (bits & 0x7fffffff > 0x7f800000) repairColumns(weights, tokens, width, column, 1, output);
        }
    }
    return width;
}

// Cold replay gives the scalar reference's first-NaN payload precedence.
noinline fn repairColumns(weights: []const u16, tokens: []const u32, width: usize, offset: usize, len: usize, output: []f32) void {
    @setFloatMode(.strict);
    for (offset..offset + len) |column| {
        var total: f64 = 0;
        for (tokens) |token| {
            const bits: u32 = @as(u32, weights[@as(usize, token) * width + column]) << 16;
            if (total == total) total += @as(f32, @bitCast(bits));
        }
        const mean: f32 = @floatCast(total / @as(f64, @floatFromInt(tokens.len)));
        const bits: u32 = @bitCast(mean);
        output[column] = @bitCast((bits +% 0x7fff +% ((bits >> 16) & 1)) & 0xffff0000);
    }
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
