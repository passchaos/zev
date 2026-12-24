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
        return finish(weights.ptr, tokens.ptr, tokens.len, total, if (tokens.len == 3) 3 else 2, output.ptr);
    }
    const count: f64 = @floatFromInt(@as(isize, @bitCast(tokens.len)));
    // Output is only written after every token passes bounds checking.
    var total: f64 = 0;
    var i: usize = 0;
    while (i + 1 < tokens.len) : (i += 2) {
        const a = tokens[i];
        const b = tokens[i + 1];
        if (@max(a, b) >= weights.len) return 0;
        total += decode(weights[a]);
        total += decode(weights[b]);
    }
    if (i < tokens.len) {
        const id = tokens[i];
        if (id >= weights.len) return 0;
        total += decode(weights[id]);
    }
    return finish(weights.ptr, tokens.ptr, tokens.len, total, count, output.ptr);
}

inline fn decode(word: u16) f32 {
    return @bitCast(@as(u32, word) << 16);
}

inline fn finish(weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, initial: f64, count: f64, output_ptr: [*]f32) usize {
    @setFloatMode(.strict);
    const mean: f32 = @floatCast(initial / count);
    const bits: u32 = @bitCast(mean);
    output_ptr[0] = @bitCast((bits +% 0x7fff +% ((bits >> 16) & 1)) & 0xffff0000);
    if (initial != initial) repairScalar(weights_ptr, tokens_ptr, token_len, output_ptr);
    return 1;
}

noinline fn repairScalar(weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, output_ptr: [*]f32) void {
    @setFloatMode(.strict);
    var total: f64 = 0;
    for (tokens_ptr[0..token_len]) |id| {
        if (total == total) total += decode(weights_ptr[id]);
    }
    const mean: f32 = @floatCast(total / @as(f64, @floatFromInt(@as(isize, @bitCast(token_len)))));
    const bits: u32 = @bitCast(mean);
    output_ptr[0] = @bitCast((bits +% 0x7fff +% ((bits >> 16) & 1)) & 0xffff0000);
}
