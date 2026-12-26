//! Ordered BF16 lexical mean entry for widths >= 2: validates geometry before
//! any output write, handles exact single-token integer expansion, and routes
//! multi-token requests to short overlapping SIMD or 32-column physical tiles.
const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");
const tiles = @import("lexical_tiles.zig");

const fast_ctz = builtin.cpu.arch != .x86_64 or std.Target.x86.featureSetHas(builtin.cpu.features, .bmi);

pub noinline fn compute(weights: []const u16, tokens: []const u32, width: usize, output: []f32) usize {
    @setFloatMode(.strict);
    if (width == 1) return @import("lexical_scalar.zig").compute(weights, tokens, output);
    if (width == 0 or tokens.len == 0 or output.len < width) return 0;
    const rows = if (comptime fast_ctz) (if ((width & (width - 1)) == 0) blk: {
        if ((weights.len & (width - 1)) != 0) return 0;
        break :blk weights.len >> @intCast(@ctz(width));
    } else blk: {
        if (weights.len % width != 0) return 0;
        break :blk weights.len / width;
    }) else blk: {
        if (weights.len % width != 0) return 0;
        break :blk weights.len / width;
    };
    if (tokens.len == 1) {
        const id = tokens[0];
        if (id >= rows) return 0;
        singleToken(weights[@as(usize, id) * width ..][0..width], output);
        return width;
    }
    return tiles.computeWithRows(weights, tokens, width, rows, output);
}

// BF16 -> f32 -> f64, add to +0, divide by one, and round back to BF16
// preserve every input bit except negative zero and the signaling-NaN quiet bit.
fn singleToken(row: []const u16, output: []f32) void {
    const len = row.len;
    if (len >= 16) {
        const Words16 = z.Block(u16, .{ .fixed = 16 });
        var chunks = Words16.chunks(len);
        while (chunks.full()) |chunk| storeSingle(Words16, row[chunk.offset..], output[chunk.offset..]);
        if (chunks.tail() != null) storeSingle(Words16, row[len - 16 ..], output[len - 16 ..]);
        return;
    }
    if (len >= 8) {
        const Words8 = z.Block(u16, .{ .fixed = 8 });
        storeSingle(Words8, row[0..8], output[0..8]);
        if (len > 8) storeSingle(Words8, row[len - 8 ..], output[len - 8 ..]);
        return;
    }
    if (len >= 4) {
        const Words4 = z.Block(u16, .{ .fixed = 4 });
        storeSingle(Words4, row[0..4], output[0..4]);
        if (len > 4) storeSingle(Words4, row[len - 4 ..], output[len - 4 ..]);
        return;
    }
    const Words2 = z.Block(u16, .{ .fixed = 2 });
    storeSingle(Words2, row[0..2], output[0..2]);
    if (len > 2) storeSingle(Words2, row[len - 2 ..], output[len - 2 ..]);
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
