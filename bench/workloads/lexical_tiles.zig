//! Validated multi-column BF16 mean tiles:
//! - widths 2..36 route to single-pass overlapping SIMD in lexical_short
//! - widths >= 37 with <= 64 tokens prepare row pointers once (with SIMD bounds
//!   validation) and stream 32-column physical tiles with 2x token unrolling,
//!   in-order unpack for small token counts (<= 8) and even/odd unpack for
//!   longer sequences, single-copy overlapping 32-col tail, 16/8/4/1 tails,
//!   and exact pow2/FMA division.
const short = @import("lexical_short.zig");

const D4 = short.D4;
const Div4 = short.Div4;
const U32x8 = @Vector(8, u32);

pub fn computeValidated(weights: []const u16, tokens: []const u32, width: usize, output: []f32) usize {
    if (width <= 36) return short.compute(false, weights.ptr, tokens.ptr, tokens.len, width, 0, output.ptr);
    if (tokens.len <= 64) return prepared32Dispatch(false, weights.ptr, tokens.ptr, tokens.len, width, 0, output.ptr);
    return wideUnpreparedDispatch(false, weights.ptr, tokens.ptr, tokens.len, width, 0, output.ptr);
}

pub inline fn computeWithRows(weights: []const u16, tokens: []const u32, width: usize, rows: usize, output: []f32) usize {
    if (width <= 36) return short.compute(true, weights.ptr, tokens.ptr, tokens.len, width, rows, output.ptr);
    if (tokens.len <= 64) return prepared32Dispatch(true, weights.ptr, tokens.ptr, tokens.len, width, rows, output.ptr);
    return wideUnpreparedDispatch(true, weights.ptr, tokens.ptr, tokens.len, width, rows, output.ptr);
}

inline fn prepared32Dispatch(comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, rows_limit: usize, output_ptr: [*]f32) usize {
    if (token_len >= 2 and (token_len & (token_len - 1)) == 0)
        return prepared32(true, true, check_rows, weights_ptr, tokens_ptr, token_len, width, rows_limit, output_ptr);
    if (token_len <= 8)
        return prepared32(false, false, check_rows, weights_ptr, tokens_ptr, token_len, width, rows_limit, output_ptr);
    return prepared32(false, true, check_rows, weights_ptr, tokens_ptr, token_len, width, rows_limit, output_ptr);
}

inline fn wideUnpreparedDispatch(comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, rows_limit: usize, output_ptr: [*]f32) usize {
    if ((token_len & (token_len - 1)) == 0)
        return wideUnprepared32(true, check_rows, weights_ptr, tokens_ptr, token_len, width, rows_limit, output_ptr);
    return wideUnprepared32(false, check_rows, weights_ptr, tokens_ptr, token_len, width, rows_limit, output_ptr);
}

inline fn validateTokens(tokens_ptr: [*]const u32, token_len: usize, rows_limit: usize) bool {
    var i: usize = 0;
    if (token_len >= 8) {
        var vmax: U32x8 = @as(*align(1) const [8]u32, @ptrCast(tokens_ptr)).*;
        i = 8;
        while (i + 8 <= token_len) : (i += 8) {
            const v: U32x8 = @as(*align(1) const [8]u32, @ptrCast(tokens_ptr + i)).*;
            vmax = @max(vmax, v);
        }
        if (i < token_len) {
            const v: U32x8 = @as(*align(1) const [8]u32, @ptrCast(tokens_ptr + token_len - 8)).*;
            vmax = @max(vmax, v);
        }
        return @reduce(.Max, vmax) < rows_limit;
    }
    while (i < token_len) : (i += 1) {
        if (tokens_ptr[i] >= rows_limit) return false;
    }
    return true;
}

inline fn accumRow32(comptime even_odd: bool, totals: *[8]D4.V, base: [*]const u16, offset: usize) void {
    @setFloatMode(.strict);
    const row = (base + offset)[0..32];
    inline for (0..4) |g| {
        if (comptime even_odd)
            short.accumulate8EvenOdd(&totals[g * 2], &totals[g * 2 + 1], row[g * 8 ..][0..8])
        else
            short.accumulate8InOrder(&totals[g * 2], &totals[g * 2 + 1], row[g * 8 ..][0..8]);
    }
}

inline fn accumPreparedTile32(comptime pow2: bool, comptime even_odd: bool, rows: []const [*]const u16, offset: usize) [8]D4.V {
    @setFloatMode(.strict);
    var totals: [8]D4.V = @splat(D4.splat(0));
    var i: usize = 0;
    if (comptime pow2) {
        if (rows.len < 2) unreachable;
        while (i + 4 <= rows.len) : (i += 4) {
            accumRow32(even_odd, &totals, rows[i], offset);
            accumRow32(even_odd, &totals, rows[i + 1], offset);
            accumRow32(even_odd, &totals, rows[i + 2], offset);
            accumRow32(even_odd, &totals, rows[i + 3], offset);
        }
        if (i < rows.len) {
            accumRow32(even_odd, &totals, rows[i], offset);
            accumRow32(even_odd, &totals, rows[i + 1], offset);
        }
    } else {
        while (i + 2 <= rows.len) : (i += 2) {
            accumRow32(even_odd, &totals, rows[i], offset);
            accumRow32(even_odd, &totals, rows[i + 1], offset);
        }
        if (i < rows.len) accumRow32(even_odd, &totals, rows[i], offset);
    }
    return totals;
}

noinline fn prepared32(comptime pow2: bool, comptime even_odd: bool, comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, rows_limit: usize, output_ptr: [*]f32) usize {
    @setFloatMode(.strict);
    if (width < 32 or (pow2 and token_len < 2)) unreachable;
    if (check_rows and !validateTokens(tokens_ptr, token_len, rows_limit)) return 0;
    var rows_buf: [64][*]const u16 = undefined;
    var i: usize = 0;
    while (i + 4 <= token_len) : (i += 4) {
        rows_buf[i] = weights_ptr + @as(usize, tokens_ptr[i]) * width;
        rows_buf[i + 1] = weights_ptr + @as(usize, tokens_ptr[i + 1]) * width;
        rows_buf[i + 2] = weights_ptr + @as(usize, tokens_ptr[i + 2]) * width;
        rows_buf[i + 3] = weights_ptr + @as(usize, tokens_ptr[i + 3]) * width;
    }
    while (i < token_len) : (i += 1) {
        rows_buf[i] = weights_ptr + @as(usize, tokens_ptr[i]) * width;
    }
    const rows = rows_buf[0..token_len];
    const div = Div4.init(token_len);
    var offset: usize = 0;
    while (true) {
        const totals = accumPreparedTile32(pow2, even_odd, rows, offset);
        storeTile32(pow2, even_odd, weights_ptr, tokens_ptr, token_len, width, offset, totals, div, output_ptr);
        offset += 32;
        if (offset >= width) return width;
        if (width - offset < 32) {
            if (width - offset > 16) {
                offset = width - 32;
                continue;
            }
            break;
        }
    }
    const rem = width - offset;
    if (rem > 8) {
        const tail = width - 16;
        var totals: [4]D4.V = @splat(D4.splat(0));
        for (rows) |base| {
            const row = (base + tail)[0..16];
            if (comptime even_odd) {
                short.accumulate8EvenOdd(&totals[0], &totals[1], row[0..8]);
                short.accumulate8EvenOdd(&totals[2], &totals[3], row[8..16]);
            } else {
                short.accumulate8InOrder(&totals[0], &totals[1], row[0..8]);
                short.accumulate8InOrder(&totals[2], &totals[3], row[8..16]);
            }
        }
        storeTile16(pow2, even_odd, weights_ptr, tokens_ptr, token_len, width, tail, totals, div, output_ptr);
    } else if (rem > 4) {
        const tail = width - 8;
        var t0 = D4.splat(0);
        var t1 = D4.splat(0);
        for (rows) |base| {
            if (comptime even_odd) short.accumulate8EvenOdd(&t0, &t1, (base + tail)[0..8]) else short.accumulate8InOrder(&t0, &t1, (base + tail)[0..8]);
        }
        store8(pow2, even_odd, weights_ptr, tokens_ptr, token_len, width, tail, t0, t1, div, output_ptr);
    } else if (rem == 1) {
        const col = width - 1;
        var total: f64 = 0;
        var k: usize = 0;
        while (k + 4 <= rows.len) : (k += 4) {
            total += short.decodeWord(rows[k][col]);
            total += short.decodeWord(rows[k + 1][col]);
            total += short.decodeWord(rows[k + 2][col]);
            total += short.decodeWord(rows[k + 3][col]);
        }
        while (k < rows.len) : (k += 1) total += short.decodeWord(rows[k][col]);
        if (short.roundStoreScalar(pow2, total, div, &output_ptr[col])) short.repairColumns(weights_ptr, tokens_ptr, token_len, width, col, 1, output_ptr);
    } else {
        const tail = width - 4;
        var total = D4.splat(0);
        var k: usize = 0;
        while (k + 2 <= rows.len) : (k += 2) {
            total += short.load4F64((rows[k] + tail)[0..4]);
            total += short.load4F64((rows[k + 1] + tail)[0..4]);
        }
        if (k < rows.len) total += short.load4F64((rows[k] + tail)[0..4]);
        store4(pow2, weights_ptr, tokens_ptr, token_len, width, tail, total, div, output_ptr);
    }
    return width;
}

inline fn accumDirectTile32(weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, offset: usize) [8]D4.V {
    @setFloatMode(.strict);
    var totals: [8]D4.V = @splat(D4.splat(0));
    const base = weights_ptr + offset;
    var i: usize = 0;
    while (i + 1 < token_len) : (i += 2) {
        const r0 = (base + @as(usize, tokens_ptr[i]) * width)[0..32];
        const r1 = (base + @as(usize, tokens_ptr[i + 1]) * width)[0..32];
        inline for (0..4) |g| {
            short.accumulate8EvenOdd(&totals[g * 2], &totals[g * 2 + 1], r0[g * 8 ..][0..8]);
            short.accumulate8EvenOdd(&totals[g * 2], &totals[g * 2 + 1], r1[g * 8 ..][0..8]);
        }
    }
    if (i < token_len) {
        const r = (base + @as(usize, tokens_ptr[i]) * width)[0..32];
        inline for (0..4) |g| short.accumulate8EvenOdd(&totals[g * 2], &totals[g * 2 + 1], r[g * 8 ..][0..8]);
    }
    return totals;
}

noinline fn wideUnprepared32(comptime pow2: bool, comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, rows_limit: usize, output_ptr: [*]f32) usize {
    @setFloatMode(.strict);
    if (width < 32) unreachable;
    if (check_rows and !validateTokens(tokens_ptr, token_len, rows_limit)) return 0;
    const div = Div4.init(token_len);
    var offset: usize = 0;
    while (true) {
        const totals = accumDirectTile32(weights_ptr, tokens_ptr, token_len, width, offset);
        storeTile32(pow2, true, weights_ptr, tokens_ptr, token_len, width, offset, totals, div, output_ptr);
        offset += 32;
        if (offset >= width) return width;
        if (width - offset < 32) {
            if (width - offset > 16) {
                offset = width - 32;
                continue;
            }
            break;
        }
    }
    const rem = width - offset;
    if (rem > 8) {
        const tail = width - 16;
        const base = weights_ptr + tail;
        var totals: [4]D4.V = @splat(D4.splat(0));
        for (tokens_ptr[0..token_len]) |token| {
            const row = (base + @as(usize, token) * width)[0..16];
            short.accumulate8EvenOdd(&totals[0], &totals[1], row[0..8]);
            short.accumulate8EvenOdd(&totals[2], &totals[3], row[8..16]);
        }
        storeTile16(pow2, true, weights_ptr, tokens_ptr, token_len, width, tail, totals, div, output_ptr);
    } else if (rem > 4) {
        const tail = width - 8;
        const base = weights_ptr + tail;
        var t0 = D4.splat(0);
        var t1 = D4.splat(0);
        for (tokens_ptr[0..token_len]) |token| short.accumulate8EvenOdd(&t0, &t1, (base + @as(usize, token) * width)[0..8]);
        store8(pow2, true, weights_ptr, tokens_ptr, token_len, width, tail, t0, t1, div, output_ptr);
    } else if (rem == 1) {
        const col = width - 1;
        var total: f64 = 0;
        for (tokens_ptr[0..token_len]) |token| total += short.decodeWord(weights_ptr[@as(usize, token) * width + col]);
        if (short.roundStoreScalar(pow2, total, div, &output_ptr[col])) short.repairColumns(weights_ptr, tokens_ptr, token_len, width, col, 1, output_ptr);
    } else {
        const tail = width - 4;
        const base = weights_ptr + tail;
        var total = D4.splat(0);
        for (tokens_ptr[0..token_len]) |token| total += short.load4F64((base + @as(usize, token) * width)[0..4]);
        store4(pow2, weights_ptr, tokens_ptr, token_len, width, tail, total, div, output_ptr);
    }
    return width;
}

inline fn storeTile32(comptime pow2: bool, comptime even_odd: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, offset: usize, totals: [8]D4.V, div: Div4, output_ptr: [*]f32) void {
    @setFloatMode(.strict);
    var any_nan = short.roundStore8(pow2, even_odd, totals[0], totals[1], div, (output_ptr + offset)[0..8]);
    inline for (1..4) |g| {
        any_nan = any_nan | short.roundStore8(pow2, even_odd, totals[g * 2], totals[g * 2 + 1], div, (output_ptr + offset + g * 8)[0..8]);
    }
    if (@reduce(.Or, any_nan)) short.repairColumns(weights_ptr, tokens_ptr, token_len, width, offset, 32, output_ptr);
}

inline fn storeTile16(comptime pow2: bool, comptime even_odd: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, offset: usize, totals: [4]D4.V, div: Div4, output_ptr: [*]f32) void {
    @setFloatMode(.strict);
    const b0 = short.roundStore8(pow2, even_odd, totals[0], totals[1], div, (output_ptr + offset)[0..8]);
    const b1 = short.roundStore8(pow2, even_odd, totals[2], totals[3], div, (output_ptr + offset + 8)[0..8]);
    if (@reduce(.Or, b0 | b1)) short.repairColumns(weights_ptr, tokens_ptr, token_len, width, offset, 16, output_ptr);
}

inline fn store8(comptime pow2: bool, comptime even_odd: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, offset: usize, a: D4.V, b: D4.V, div: Div4, output_ptr: [*]f32) void {
    @setFloatMode(.strict);
    const any_nan = short.roundStore8(pow2, even_odd, a, b, div, (output_ptr + offset)[0..8]);
    if (@reduce(.Or, any_nan)) short.repairColumns(weights_ptr, tokens_ptr, token_len, width, offset, 8, output_ptr);
}

inline fn store4(comptime pow2: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, offset: usize, total: D4.V, div: Div4, output_ptr: [*]f32) void {
    @setFloatMode(.strict);
    const any_nan = short.roundStore4(pow2, total, div, (output_ptr + offset)[0..4]);
    if (@reduce(.Or, any_nan)) short.repairColumns(weights_ptr, tokens_ptr, token_len, width, offset, 4, output_ptr);
}
