//! Validated multi-column BF16 mean tiles: widths 2..31 route to single-pass
//! overlapping SIMD in lexical_short; widths >= 32 use eight physical
//! four-column f64 accumulators with 128-bit zero-interleave BF16 unpack,
//! bounded row-pointer preparation up to 64 tokens, and two-token unrolled
//! fallback for longer sequences.
//! Caller of computeValidated guarantees width >= 2, at least two tokens,
//! complete weight rows, valid token IDs, sufficient output capacity, and
//! non-overlapping buffers.
const short = @import("lexical_short.zig");

const D4 = short.D4;
const Float4 = short.Float4;
const Float8 = short.Float8;
const Bits8 = short.Bits8;

pub fn computeValidated(weights: []const u16, tokens: []const u32, width: usize, output: []f32) usize {
    if (width < 32) return short.compute(false, weights.ptr, tokens.ptr, tokens.len, width, 0, output.ptr);
    if (tokens.len <= 64) return prepared32(false, weights.ptr, tokens.ptr, tokens.len, width, 0, output.ptr);
    return wideUnprepared(false, weights.ptr, tokens.ptr, tokens.len, width, 0, output.ptr);
}

// Entry from lexical_ordered where geometry/capacity are validated and token
// IDs are checked against rows before any output element is written.
pub inline fn computeWithRows(weights: []const u16, tokens: []const u32, width: usize, rows: usize, output: []f32) usize {
    if (width < 32) return short.compute(true, weights.ptr, tokens.ptr, tokens.len, width, rows, output.ptr);
    if (tokens.len <= 64) return prepared32(true, weights.ptr, tokens.ptr, tokens.len, width, rows, output.ptr);
    return wideUnprepared(true, weights.ptr, tokens.ptr, tokens.len, width, rows, output.ptr);
}

noinline fn prepared32(comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, rows_limit: usize, output_ptr: [*]f32) usize {
    @setFloatMode(.strict);
    var rows_buf: [64][*]const u16 = undefined;
    var i: usize = 0;
    while (i + 4 <= token_len) : (i += 4) {
        const t0 = tokens_ptr[i];
        const t1 = tokens_ptr[i + 1];
        const t2 = tokens_ptr[i + 2];
        const t3 = tokens_ptr[i + 3];
        if (check_rows and @max(@max(t0, t1), @max(t2, t3)) >= rows_limit) return 0;
        rows_buf[i] = weights_ptr + @as(usize, t0) * width;
        rows_buf[i + 1] = weights_ptr + @as(usize, t1) * width;
        rows_buf[i + 2] = weights_ptr + @as(usize, t2) * width;
        rows_buf[i + 3] = weights_ptr + @as(usize, t3) * width;
    }
    while (i < token_len) : (i += 1) {
        const t = tokens_ptr[i];
        if (check_rows and t >= rows_limit) return 0;
        rows_buf[i] = weights_ptr + @as(usize, t) * width;
    }
    const rows = rows_buf[0..token_len];
    const count: D4.V = @splat(short.countToF64(token_len));
    var offset: usize = 0;
    while (width - offset >= 32) : (offset += 32) {
        var totals: [8]D4.V = @splat(D4.splat(0));
        for (rows) |base| {
            const row = (base + offset)[0..32];
            inline for (0..4) |g| short.accumulate8(&totals[g * 2], &totals[g * 2 + 1], row[g * 8 ..][0..8]);
        }
        storeTile32(weights_ptr, tokens_ptr, token_len, width, offset, totals, count, output_ptr);
    }
    while (width - offset >= 8) : (offset += 8) {
        var t0 = D4.splat(0);
        var t1 = D4.splat(0);
        for (rows) |base| short.accumulate8(&t0, &t1, (base + offset)[0..8]);
        store8(weights_ptr, tokens_ptr, token_len, width, offset, t0, t1, count, output_ptr);
    }
    if (offset < width) {
        if (width - offset >= 4) {
            var total = D4.splat(0);
            for (rows) |base| total += short.load4F64((base + offset)[0..4]);
            store4(weights_ptr, tokens_ptr, token_len, width, offset, total, count, output_ptr);
            offset += 4;
        }
        if (offset < width) {
            // width >= 32 guarantees width - 4 >= 28 is strictly in bounds.
            const tail = width - 4;
            var total = D4.splat(0);
            for (rows) |base| total += short.load4F64((base + tail)[0..4]);
            store4(weights_ptr, tokens_ptr, token_len, width, tail, total, count, output_ptr);
        }
    }
    return width;
}

noinline fn wideUnprepared(comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, rows_limit: usize, output_ptr: [*]f32) usize {
    @setFloatMode(.strict);
    if (check_rows) {
        for (tokens_ptr[0..token_len]) |token| if (token >= rows_limit) return 0;
    }
    const count: D4.V = @splat(short.countToF64(token_len));
    var offset: usize = 0;
    while (width - offset >= 32) : (offset += 32) {
        var totals: [8]D4.V = @splat(D4.splat(0));
        var i: usize = 0;
        while (i + 1 < token_len) : (i += 2) {
            const r0 = (weights_ptr + @as(usize, tokens_ptr[i]) * width + offset)[0..32];
            const r1 = (weights_ptr + @as(usize, tokens_ptr[i + 1]) * width + offset)[0..32];
            inline for (0..4) |g| {
                short.accumulate8(&totals[g * 2], &totals[g * 2 + 1], r0[g * 8 ..][0..8]);
                short.accumulate8(&totals[g * 2], &totals[g * 2 + 1], r1[g * 8 ..][0..8]);
            }
        }
        if (i < token_len) {
            const r = (weights_ptr + @as(usize, tokens_ptr[i]) * width + offset)[0..32];
            inline for (0..4) |g| short.accumulate8(&totals[g * 2], &totals[g * 2 + 1], r[g * 8 ..][0..8]);
        }
        storeTile32(weights_ptr, tokens_ptr, token_len, width, offset, totals, count, output_ptr);
    }
    while (width - offset >= 8) : (offset += 8) {
        var t0 = D4.splat(0);
        var t1 = D4.splat(0);
        for (tokens_ptr[0..token_len]) |token| short.accumulate8(&t0, &t1, (weights_ptr + @as(usize, token) * width + offset)[0..8]);
        store8(weights_ptr, tokens_ptr, token_len, width, offset, t0, t1, count, output_ptr);
    }
    if (offset < width) {
        if (width - offset >= 4) {
            var total = D4.splat(0);
            for (tokens_ptr[0..token_len]) |token| total += short.load4F64((weights_ptr + @as(usize, token) * width + offset)[0..4]);
            store4(weights_ptr, tokens_ptr, token_len, width, offset, total, count, output_ptr);
            offset += 4;
        }
        if (offset < width) {
            const tail = width - 4;
            var total = D4.splat(0);
            for (tokens_ptr[0..token_len]) |token| total += short.load4F64((weights_ptr + @as(usize, token) * width + tail)[0..4]);
            store4(weights_ptr, tokens_ptr, token_len, width, tail, total, count, output_ptr);
        }
    }
    return width;
}

inline fn storeTile32(weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, offset: usize, totals: [8]D4.V, count: D4.V, output_ptr: [*]f32) void {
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
        Float8.store((output_ptr + offset + g * 8)[0..8], @bitCast(rounded));
    }
    if (@reduce(.Or, any_nan)) short.repairColumns(weights_ptr, tokens_ptr, token_len, width, offset, 32, output_ptr);
}

inline fn store8(weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, offset: usize, a: D4.V, b: D4.V, count: D4.V, output_ptr: [*]f32) void {
    @setFloatMode(.strict);
    short.roundStore4(a, count, (output_ptr + offset)[0..4]);
    short.roundStore4(b, count, (output_ptr + offset + 4)[0..4]);
    if (@reduce(.Or, (a != a) | (b != b))) short.repairColumns(weights_ptr, tokens_ptr, token_len, width, offset, 8, output_ptr);
}

inline fn store4(weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, offset: usize, total: D4.V, count: D4.V, output_ptr: [*]f32) void {
    @setFloatMode(.strict);
    short.roundStore4(total, count, (output_ptr + offset)[0..4]);
    if (@reduce(.Or, total != total)) short.repairColumns(weights_ptr, tokens_ptr, token_len, width, offset, 4, output_ptr);
}
