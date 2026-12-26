//! Hetu lexical mean contract, independent of checkpoint parsing: rows are BF16,
//! each column accumulates tokens in order in f64, then rounds to BF16 nearest even.
//!
//! Rows that reach `columns_per_pass` columns in a block of at least eight f64
//! lanes are handed to the wide-column kernel in `lexical_wide.zig`; narrower
//! rows keep the eight-lane chunked walk below.
const z = @import("zev");
const wide = @import("lexical_wide.zig");

pub fn lexicalMeans(weights: []const u16, tokens: []const u32, width: usize, output: []f32) usize {
    if (width == 1) return @import("lexical_scalar.zig").compute(weights, tokens, output);
    return @import("lexical_ordered.zig").compute(weights, tokens, width, output);
}

pub fn fixed8(weights: []const u16, tokens: []const u32, width: usize, output: []f32) usize {
    return compute(.{ .fixed = 8 }, weights, tokens, width, output);
}

pub fn compute(comptime width_kind: z.Width, weights: []const u16, tokens: []const u32, width: usize, output: []f32) usize {
    @setFloatMode(.strict);
    const D = z.Block(f64, width_kind);
    // The wide kernel reads one cache line per row per 32-column pass, avoids
    // shuffle-port widening, and replaces `vdivpd` with guarded exact
    // reciprocal multiplication, so it outperforms the eight-column walk for
    // every token count once a row covers at least one 32-column pass.
    if (comptime D.N >= wide.min_lanes) {
        if (width >= wide.columns_per_pass) {
            @branchHint(.unlikely);
            return wide.compute(weights, tokens, width, output);
        }
    }
    if (width == 0 or tokens.len == 0 or output.len < width) return 0;
    const rows = wide.rowCount(weights.len, width) orelse return 0;
    // A row that fits in one block validates token ids inside its single token
    // pass; the store still follows a complete, valid token walk. Wider rows
    // validate once up front because every chunk re-walks the token list.
    if (width <= D.N) return chunked(D, true, rows, weights, tokens, width, output);
    for (tokens) |token| if (token >= rows) return 0;
    return chunked(D, false, rows, weights, tokens, width, output);
}

fn chunked(comptime D: type, comptime validate_tokens: bool, rows: usize, weights: []const u16, tokens: []const u32, width: usize, output: []f32) usize {
    @setFloatMode(.strict);
    const Words = D.rebind(u16);
    const Float = D.rebind(f32);
    const Bits = D.rebind(u32);
    const count: D.V = @splat(@floatFromInt(tokens.len));
    // Vector accumulation picks its own NaN payload, so a block whose mean is
    // NaN is replayed in scalar order before the call returns. The replay is
    // cold: finite rows never enter it.
    var chunks = D.chunks(width);
    while (chunks.full()) |chunk| {
        var total = D.splat(0);
        for (tokens) |token| {
            if (validate_tokens and token >= rows) return 0;
            const row = weights[@as(usize, token) * width + chunk.offset ..];
            const words = Words.load(row);
            const bits: Bits.V = @as(Bits.V, @intCast(words)) << @as(@Vector(D.N, u5), @splat(16));
            total += @as(D.V, @floatCast(@as(Float.V, @bitCast(bits))));
        }
        const mean: Float.V = @floatCast(total / count);
        const bits: Bits.V = @bitCast(mean);
        const rounded = (bits +% Bits.splat(0x7fff) +% ((bits >> @as(@Vector(D.N, u5), @splat(16))) & Bits.splat(1))) & Bits.splat(0xffff0000);
        Float.store(output[chunk.offset..], @bitCast(rounded));
        if (@reduce(.Or, mean != mean)) {
            @branchHint(.unlikely);
            wide.repairBlock(weights, tokens, width, chunk.offset, D.N, output);
        }
    }
    if (chunks.tail()) |tail| {
        var total = D.splat(0);
        const word_tail: Words.Tail = .{ .offset = tail.offset, .len = tail.len };
        for (tokens) |token| {
            if (validate_tokens and token >= rows) return 0;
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
        if (@reduce(.Or, mean != mean)) {
            @branchHint(.unlikely);
            wide.repairBlock(weights, tokens, width, tail.offset, tail.len, output);
        }
    }
    return width;
}
