//! Single-column specialization: geometry has no remainder or row stride.
//! The public entry selects this only when width == 1.
pub inline fn compute(weights: []const u16, tokens: []const u32, output: []f32) usize {
    @setFloatMode(.strict);
    if (tokens.len == 0 or output.len == 0) return 0;
    if (tokens.len == 1) {
        const id = tokens[0];
        if (id >= weights.len) return 0;
        const word = weights[id];
        const magnitude = word & 0x7fff;
        const normalized = if (magnitude == 0) @as(u16, 0) else if (magnitude > 0x7f80) word | 0x40 else word;
        output[0] = @bitCast(@as(u32, normalized) << 16);
        return 1;
    }
    if (tokens.len <= 3) {
        const a = tokens[0];
        const b = tokens[1];
        const c = if (tokens.len == 3) tokens[2] else b;
        if (@max(a, b, c) >= weights.len) return 0;
        var total: f64 = 0;
        total += decode(weights[a]);
        total += decode(weights[b]);
        if (tokens.len == 3) total += decode(weights[c]);
        return finish(weights, tokens, total, if (tokens.len == 3) 3 else 2, output);
    }
    for (tokens) |id| if (id >= weights.len) return 0;
    const count: f64 = @floatFromInt(tokens.len);
    var total: f64 = 0;
    for (tokens) |id| total += decode(weights[id]);
    return finish(weights, tokens, total, count, output);
}

inline fn decode(word: u16) f32 {
    return @bitCast(@as(u32, word) << 16);
}

inline fn finish(weights: []const u16, tokens: []const u32, initial: f64, count: f64, output: []f32) usize {
    @setFloatMode(.strict);
    // Preserve the accumulator's first NaN, not a backend's operand preference.
    const total = if (initial != initial) firstNaN(weights, tokens) else initial;
    const mean: f32 = @floatCast(total / count);
    const bits: u32 = @bitCast(mean);
    output[0] = @bitCast((bits +% 0x7fff +% ((bits >> 16) & 1)) & 0xffff0000);
    return 1;
}

noinline fn firstNaN(weights: []const u16, tokens: []const u32) f64 {
    @setFloatMode(.strict);
    var total: f64 = 0;
    for (tokens) |id| {
        if (total == total) total += decode(weights[id]);
    }
    return total;
}
