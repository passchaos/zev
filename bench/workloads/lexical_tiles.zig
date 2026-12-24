//! Validated multi-column BF16 mean tiles: 32-column tiles use eight physical
//! four-column f64 accumulators with 128-bit zero-interleave BF16 unpack (no
//! shifts or 256-bit lane splits), bounded row-pointer preparation up to 64
//! tokens, and two-token unrolled fallback for longer sequences.
//! Caller guarantees width >= 2, at least two tokens, complete weight rows,
//! valid token IDs, sufficient output capacity, and non-overlapping buffers.
const z = @import("zev");

const D4 = z.Block(f64, .{ .fixed = 4 });
const Words4 = D4.rebind(u16);
const Words8 = z.Block(u16, .{ .fixed = 8 });
const Float4 = z.Block(f32, .{ .fixed = 4 });
const Float8 = z.Block(f32, .{ .fixed = 8 });
const Bits4 = D4.rebind(u32);
const Bits8 = z.Block(u32, .{ .fixed = 8 });
const zeros8: Words8.V = @splat(0);
// Pure 128-bit zero-interleave places each BF16 word in the high 16 bits of
// an f32 lane without shifts or 256-bit cross-lane extracts.
const lo_words: @Vector(8, i32) = .{ -1, 0, -2, 1, -3, 2, -4, 3 };
const hi_words: @Vector(8, i32) = .{ -5, 4, -6, 5, -7, 6, -8, 7 };

pub fn computeValidated(weights: []const u16, tokens: []const u32, width: usize, output: []f32) usize {
    if (width >= 32 and tokens.len <= 64) {
        // Bounded stack storage, not a token-count restriction: longer requests
        // fall through to the exact two-token unprepared loop below.
        var rows: [64][*]const u16 = undefined;
        for (tokens, 0..) |token, i| rows[i] = weights.ptr + @as(usize, token) * width;
        return prepared32(weights, tokens, width, output, rows[0..tokens.len]);
    }
    return general(weights, tokens, width, output);
}

fn prepared32(weights: []const u16, tokens: []const u32, width: usize, output: []f32, rows: []const [*]const u16) usize {
    @setFloatMode(.strict);
    const count: D4.V = @splat(@floatFromInt(tokens.len));
    var offset: usize = 0;
    while (width - offset >= 32) : (offset += 32) {
        var totals: [8]D4.V = @splat(D4.splat(0));
        for (rows) |base| {
            const row = (base + offset)[0..32];
            inline for (0..4) |g| accumulate8(&totals[g * 2], &totals[g * 2 + 1], row[g * 8 ..][0..8]);
        }
        storeTile32(weights, tokens, width, offset, totals, count, output);
    }
    var chunks = D4.chunks(width - offset);
    while (chunks.full()) |chunk| {
        var total = D4.splat(0);
        for (rows) |base| {
            const words = Words4.load((base + offset + chunk.offset)[0..4]);
            const bits: Bits4.V = @as(Bits4.V, @intCast(words)) << @as(@Vector(4, u5), @splat(16));
            total += @as(D4.V, @floatCast(@as(Float4.V, @bitCast(bits))));
        }
        store4(weights, tokens, width, offset + chunk.offset, total, count, output);
    }
    if (chunks.tail()) |tail| scalarTail(weights, tokens, width, offset + tail.offset, output);
    return width;
}

fn general(weights: []const u16, tokens: []const u32, width: usize, output: []f32) usize {
    @setFloatMode(.strict);
    const count: D4.V = @splat(@floatFromInt(tokens.len));
    var offset: usize = 0;
    while (width - offset >= 32) : (offset += 32) {
        var totals: [8]D4.V = @splat(D4.splat(0));
        var i: usize = 0;
        while (i + 1 < tokens.len) : (i += 2) {
            const r0 = weights[@as(usize, tokens[i]) * width + offset ..][0..32];
            const r1 = weights[@as(usize, tokens[i + 1]) * width + offset ..][0..32];
            inline for (0..4) |g| {
                accumulate8(&totals[g * 2], &totals[g * 2 + 1], r0[g * 8 ..][0..8]);
                accumulate8(&totals[g * 2], &totals[g * 2 + 1], r1[g * 8 ..][0..8]);
            }
        }
        if (i < tokens.len) {
            const r = weights[@as(usize, tokens[i]) * width + offset ..][0..32];
            inline for (0..4) |g| accumulate8(&totals[g * 2], &totals[g * 2 + 1], r[g * 8 ..][0..8]);
        }
        storeTile32(weights, tokens, width, offset, totals, count, output);
    }
    var chunks = Words8.chunks(width - offset);
    while (chunks.full()) |chunk| {
        var t0 = D4.splat(0);
        var t1 = D4.splat(0);
        for (tokens) |token| accumulate8(&t0, &t1, weights[@as(usize, token) * width + offset + chunk.offset ..][0..8]);
        store8(weights, tokens, width, offset + chunk.offset, t0, t1, count, output);
    }
    if (chunks.tail()) |tail| {
        var col = offset + tail.offset;
        if (width - col >= 4) {
            var total = D4.splat(0);
            for (tokens) |token| {
                const words = Words4.load(weights[@as(usize, token) * width + col ..][0..4]);
                const bits: Bits4.V = @as(Bits4.V, @intCast(words)) << @as(@Vector(4, u5), @splat(16));
                total += @as(D4.V, @floatCast(@as(Float4.V, @bitCast(bits))));
            }
            store4(weights, tokens, width, col, total, count, output);
            col += 4;
        }
        scalarTail(weights, tokens, width, col, output);
    }
    return width;
}

inline fn accumulate8(lo_acc: *D4.V, hi_acc: *D4.V, words_slice: []const u16) void {
    @setFloatMode(.strict);
    const words = Words8.load(words_slice);
    const lo: Float4.V = @bitCast(@shuffle(u16, words, zeros8, lo_words));
    const hi: Float4.V = @bitCast(@shuffle(u16, words, zeros8, hi_words));
    lo_acc.* += @as(D4.V, @floatCast(lo));
    hi_acc.* += @as(D4.V, @floatCast(hi));
}

inline fn storeTile32(weights: []const u16, tokens: []const u32, width: usize, offset: usize, totals: [8]D4.V, count: D4.V, output: []f32) void {
    @setFloatMode(.strict);
    var any_nan = @as(@Vector(4, bool), @splat(false));
    inline for (0..4) |g| {
        const a = totals[g * 2];
        const b = totals[g * 2 + 1];
        any_nan = any_nan | (a != a) | (b != b);
        const lo: Float4.V = @floatCast(a / count);
        const hi: Float4.V = @floatCast(b / count);
        const mean: Float8.V = @shuffle(f32, lo, hi, @Vector(8, i32){ 0, 1, 2, 3, -1, -2, -3, -4 });
        const bits: Bits8.V = @bitCast(mean);
        const rounded = (bits +% Bits8.splat(0x7fff) +% ((bits >> @as(@Vector(8, u5), @splat(16))) & Bits8.splat(1))) & Bits8.splat(0xffff0000);
        Float8.store(output[offset + g * 8 ..], @bitCast(rounded));
    }
    if (@reduce(.Or, any_nan)) repairColumns(weights, tokens, width, offset, 32, output);
}

inline fn store8(weights: []const u16, tokens: []const u32, width: usize, offset: usize, a: D4.V, b: D4.V, count: D4.V, output: []f32) void {
    @setFloatMode(.strict);
    const lo: Float4.V = @floatCast(a / count);
    const hi: Float4.V = @floatCast(b / count);
    const mean: Float8.V = @shuffle(f32, lo, hi, @Vector(8, i32){ 0, 1, 2, 3, -1, -2, -3, -4 });
    const bits: Bits8.V = @bitCast(mean);
    const rounded = (bits +% Bits8.splat(0x7fff) +% ((bits >> @as(@Vector(8, u5), @splat(16))) & Bits8.splat(1))) & Bits8.splat(0xffff0000);
    Float8.store(output[offset..], @bitCast(rounded));
    if (@reduce(.Or, (a != a) | (b != b))) repairColumns(weights, tokens, width, offset, 8, output);
}

inline fn store4(weights: []const u16, tokens: []const u32, width: usize, offset: usize, total: D4.V, count: D4.V, output: []f32) void {
    @setFloatMode(.strict);
    const mean: Float4.V = @floatCast(total / count);
    const bits: Bits4.V = @bitCast(mean);
    const rounded = (bits +% Bits4.splat(0x7fff) +% ((bits >> @as(@Vector(4, u5), @splat(16))) & Bits4.splat(1))) & Bits4.splat(0xffff0000);
    Float4.store(output[offset..], @bitCast(rounded));
    if (@reduce(.Or, total != total)) repairColumns(weights, tokens, width, offset, 4, output);
}

inline fn scalarTail(weights: []const u16, tokens: []const u32, width: usize, start: usize, output: []f32) void {
    @setFloatMode(.strict);
    for (start..width) |column| {
        var total: f64 = 0;
        for (tokens) |token| {
            const bits: u32 = @as(u32, weights[@as(usize, token) * width + column]) << 16;
            total += @as(f32, @bitCast(bits));
        }
        const mean: f32 = @floatCast(total / @as(f64, @floatFromInt(tokens.len)));
        const bits: u32 = @bitCast(mean);
        output[column] = @bitCast((bits +% 0x7fff +% ((bits >> 16) & 1)) & 0xffff0000);
        if (total != total) repairColumns(weights, tokens, width, column, 1, output);
    }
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
