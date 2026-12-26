//! Short multi-column (2 <= width <= 36) BF16 lexical mean kernels and shared
//! BF16/f64 micro-helpers. Uses exact in-bounds overlapping SIMD chunks so every
//! width 2..36 validates and accumulates in a single pass over tokens before
//! writing any output, with zero out-of-bounds accesses and a single deferred
//! cold NaN/non-finite replay.
const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

pub const D2 = z.Block(f64, .{ .fixed = 2 });
pub const D4 = z.Block(f64, .{ .fixed = 4 });
pub const Words2 = D2.rebind(u16);
pub const Words4 = D4.rebind(u16);
pub const Words8 = z.Block(u16, .{ .fixed = 8 });
pub const Float2 = D2.rebind(f32);
pub const Float4 = D4.rebind(f32);
pub const Float8 = z.Block(f32, .{ .fixed = 8 });
pub const Bits2 = D2.rebind(u32);
pub const Bits4 = D4.rebind(u32);
pub const Bits8 = z.Block(u32, .{ .fixed = 8 });

pub const is_little_endian = builtin.cpu.arch.endian() == .little;
pub const has_fma = builtin.zig_backend == .stage2_llvm and builtin.cpu.arch == .x86_64 and
    std.Target.x86.featureSetHas(builtin.cpu.features, .fma);

const zeros2: Words2.V = @splat(0);
const zeros4: Words4.V = @splat(0);
const zeros8: Words8.V = @splat(0);
const lo2_idx: @Vector(4, i32) = .{ -1, 0, -2, 1 };
const lo4_idx: @Vector(8, i32) = .{ -1, 0, -2, 1, -3, 2, -4, 3 };
const punpck_lo_idx: @Vector(8, i32) = .{ 0, -1, 1, -2, 2, -3, 3, -4 };
const punpck_hi_idx: @Vector(8, i32) = .{ 4, -5, 5, -6, 6, -7, 7, -8 };

// Exact IEEE-754 reciprocals 1.0 / i for 1 <= i <= 64, eliminating scalar vdivsd
// latency on short and prepared token counts.
const inv_table: [65]f64 = blk: {
    var t: [65]f64 = undefined;
    t[0] = 0.0;
    for (1..65) |i| t[i] = 1.0 / @as(f64, @floatFromInt(i));
    break :blk t;
};

pub inline fn countToF64(n: usize) f64 {
    return @floatFromInt(@as(isize, @bitCast(n)));
}

pub inline fn invCount(n: usize, count_scalar: f64) f64 {
    @setFloatMode(.strict);
    if (n <= 64) return inv_table[n];
    return 1.0 / count_scalar;
}

pub inline fn decodeWord(word: u16) f32 {
    return @bitCast(@as(u32, word) << 16);
}

pub const Div4 = struct {
    count_s: f64,
    inv_s: f64,
    count: D4.V,
    inv: D4.V,

    pub inline fn init(token_len: usize) Div4 {
        @setFloatMode(.strict);
        const c = countToF64(token_len);
        const inv = invCount(token_len, c);
        return .{
            .count_s = c,
            .inv_s = inv,
            .count = @splat(c),
            .inv = @splat(inv),
        };
    }

    pub inline fn quotient(self: Div4, comptime pow2: bool, total: D4.V) D4.V {
        @setFloatMode(.strict);
        if (comptime pow2) return total * self.inv;
        if (comptime has_fma) {
            // Exact Newton-Raphson FMA remainder step: for all finite BF16 sums,
            // |exact - total/count| <= 2^-104 * |y| << min distance to any f32
            // halfway tie, so f32(exact) == f32(total/count) bit-for-bit.
            // +-Inf and NaN yield NaN, caught by exact != exact -> repairColumns.
            const q = total * self.inv;
            const r = @mulAdd(D4.V, -q, self.count, total);
            return @mulAdd(D4.V, r, self.inv, q);
        }
        return total / self.count;
    }

    pub inline fn quotientScalar(self: Div4, comptime pow2: bool, total: f64) f64 {
        @setFloatMode(.strict);
        if (comptime pow2) return total * self.inv_s;
        if (comptime has_fma) {
            const q = total * self.inv_s;
            const r = @mulAdd(f64, -q, self.count_s, total);
            return @mulAdd(f64, r, self.inv_s, q);
        }
        return total / self.count_s;
    }
};

pub inline fn load2F64(words_slice: []const u16) D2.V {
    @setFloatMode(.strict);
    const words = Words2.load(words_slice);
    const floats: Float2.V = @bitCast(@shuffle(u16, words, zeros2, lo2_idx));
    return @floatCast(floats);
}

pub inline fn load4F64(words_slice: []const u16) D4.V {
    @setFloatMode(.strict);
    const words = Words4.load(words_slice);
    const floats: Float4.V = @bitCast(@shuffle(u16, words, zeros4, lo4_idx));
    return @floatCast(floats);
}

// Single 16-byte load + vpunpcklwd/vpunpckhwd (in-order lanes: zero merge shuffle).
pub inline fn accumulate8InOrder(lo_acc: *D4.V, hi_acc: *D4.V, words_slice: []const u16) void {
    @setFloatMode(.strict);
    const raw: u128 = @as(*align(1) const u128, @ptrCast(words_slice.ptr)).*;
    const words: Words8.V = @bitCast(raw);
    const lo: Float4.V = @bitCast(@shuffle(u16, zeros8, words, punpck_lo_idx));
    const hi: Float4.V = @bitCast(@shuffle(u16, zeros8, words, punpck_hi_idx));
    lo_acc.* += @as(D4.V, @floatCast(lo));
    hi_acc.* += @as(D4.V, @floatCast(hi));
}

// Single 16-byte load + even/odd shift & mask (zero shuffle-port pressure on P-core).
pub inline fn accumulate8EvenOdd(even_acc: *D4.V, odd_acc: *D4.V, words_slice: []const u16) void {
    @setFloatMode(.strict);
    if (comptime is_little_endian) {
        const packed32: Bits4.V = @as(*align(1) const [4]u32, @ptrCast(words_slice.ptr)).*;
        const even_f: Float4.V = @bitCast(packed32 << @as(@Vector(4, u5), @splat(16)));
        const odd_f: Float4.V = @bitCast(packed32 & Bits4.splat(0xffff0000));
        even_acc.* += @as(D4.V, @floatCast(even_f));
        odd_acc.* += @as(D4.V, @floatCast(odd_f));
    } else {
        accumulate8InOrder(even_acc, odd_acc, words_slice);
    }
}

pub inline fn merge8(comptime even_odd: bool, a: Float4.V, b: Float4.V) Float8.V {
    if (comptime even_odd and is_little_endian) {
        return @shuffle(f32, a, b, @Vector(8, i32){ 0, -1, 1, -2, 2, -3, 3, -4 });
    } else {
        return @shuffle(f32, a, b, @Vector(8, i32){ 0, 1, 2, 3, -1, -2, -3, -4 });
    }
}

pub inline fn roundStoreScalar(comptime pow2: bool, total: f64, div: Div4, dst: *f32) bool {
    @setFloatMode(.strict);
    const q = div.quotientScalar(pow2, total);
    const mean: f32 = @floatCast(q);
    const bits: u32 = @bitCast(mean);
    dst.* = @bitCast((bits +% 0x7fff +% ((bits >> 16) & 1)) & 0xffff0000);
    return q != q;
}

pub inline fn roundStore2(total: D2.V, token_len: usize, dst: []f32) @Vector(2, bool) {
    @setFloatMode(.strict);
    const c = countToF64(token_len);
    const count: D2.V = @splat(c);
    const q: D2.V = if (comptime has_fma) blk: {
        const inv: D2.V = @splat(invCount(token_len, c));
        const q0 = total * inv;
        const r = @mulAdd(D2.V, -q0, count, total);
        break :blk @mulAdd(D2.V, r, inv, q0);
    } else total / count;
    const mean: Float2.V = @floatCast(q);
    const bits: Bits2.V = @bitCast(mean);
    const rounded = (bits +% Bits2.splat(0x7fff) +% ((bits >> @as(@Vector(2, u5), @splat(16))) & Bits2.splat(1))) & Bits2.splat(0xffff0000);
    Float2.store(dst, @bitCast(rounded));
    return q != q;
}

pub inline fn roundStore4(comptime pow2: bool, total: D4.V, div: Div4, dst: []f32) @Vector(4, bool) {
    @setFloatMode(.strict);
    const q = div.quotient(pow2, total);
    const mean: Float4.V = @floatCast(q);
    const bits: Bits4.V = @bitCast(mean);
    const rounded = (bits +% Bits4.splat(0x7fff) +% ((bits >> @as(@Vector(4, u5), @splat(16))) & Bits4.splat(1))) & Bits4.splat(0xffff0000);
    Float4.store(dst, @bitCast(rounded));
    return q != q;
}

pub inline fn roundStore8(comptime pow2: bool, comptime even_odd: bool, a: D4.V, b: D4.V, div: Div4, dst: []f32) @Vector(4, bool) {
    @setFloatMode(.strict);
    const qa = div.quotient(pow2, a);
    const qb = div.quotient(pow2, b);
    const lo: Float4.V = @floatCast(qa);
    const hi: Float4.V = @floatCast(qb);
    const mean: Float8.V = merge8(even_odd, lo, hi);
    const bits: Bits8.V = @bitCast(mean);
    const rounded = (bits +% Bits8.splat(0x7fff) +% ((bits >> @as(@Vector(8, u5), @splat(16))) & Bits8.splat(1))) & Bits8.splat(0xffff0000);
    Float8.store(dst, @bitCast(rounded));
    return (qa != qa) | (qb != qb);
}

// Inline widths <= 16 into lexical_ordered (lean 1x loops keep entry prologue
// to push %rbx only, preserving zero overhead on width == 1); widths 17..36
// tail-call noinline mediumShort.
pub inline fn compute(comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, rows: usize, output_ptr: [*]f32) usize {
    @setFloatMode(.strict);
    if (width > 16) return mediumShort(check_rows, weights_ptr, tokens_ptr, token_len, width, rows, output_ptr);
    if (width <= 8) {
        if (width == 8) return exact8(check_rows, weights_ptr, tokens_ptr, token_len, rows, output_ptr);
        if (width >= 5) return overlapD4(2, check_rows, weights_ptr, tokens_ptr, token_len, width, rows, output_ptr);
        if (width == 4) return exactD4(check_rows, weights_ptr, tokens_ptr, token_len, rows, output_ptr);
        return width2or3(check_rows, weights_ptr, tokens_ptr, token_len, width, rows, output_ptr);
    }
    if (width <= 12) return shortPairsPlus4(1, false, false, check_rows, weights_ptr, tokens_ptr, token_len, width, rows, output_ptr);
    return shortOverlapPairs(2, false, false, check_rows, weights_ptr, tokens_ptr, token_len, width, rows, output_ptr);
}

noinline fn mediumShort(comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, rows: usize, output_ptr: [*]f32) usize {
    @setFloatMode(.strict);
    if (width <= 20) return shortPairsPlus4(2, false, false, check_rows, weights_ptr, tokens_ptr, token_len, width, rows, output_ptr);
    if (width <= 24) return shortOverlapPairs(3, true, true, check_rows, weights_ptr, tokens_ptr, token_len, width, rows, output_ptr);
    if (width <= 28) return shortPairsPlus4(3, true, true, check_rows, weights_ptr, tokens_ptr, token_len, width, rows, output_ptr);
    if (width <= 32) return shortOverlapPairs(4, true, true, check_rows, weights_ptr, tokens_ptr, token_len, width, rows, output_ptr);
    if (width == 33) return width33(check_rows, weights_ptr, tokens_ptr, token_len, rows, output_ptr);
    return shortPairsPlus4(4, true, true, check_rows, weights_ptr, tokens_ptr, token_len, width, rows, output_ptr);
}

inline fn width2or3(comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, rows: usize, output_ptr: [*]f32) usize {
    @setFloatMode(.strict);
    const tokens = tokens_ptr[0..token_len];
    if (width == 2) {
        var t0 = D2.splat(0);
        for (tokens) |token| {
            if (check_rows and token >= rows) return 0;
            t0 += load2F64((weights_ptr + @as(usize, token) * 2)[0..2]);
        }
        const bad = roundStore2(t0, token_len, output_ptr[0..2]);
        if (@reduce(.Or, bad)) repairColumns(weights_ptr, tokens_ptr, token_len, 2, 0, 2, output_ptr);
        return 2;
    }
    var t0 = D2.splat(0);
    var t1 = D2.splat(0);
    for (tokens) |token| {
        if (check_rows and token >= rows) return 0;
        const row = weights_ptr + @as(usize, token) * 3;
        t0 += load2F64(row[0..2]);
        t1 += load2F64((row + 1)[0..2]);
    }
    const b0 = roundStore2(t0, token_len, output_ptr[0..2]);
    const b1 = roundStore2(t1, token_len, (output_ptr + 1)[0..2]);
    if (@reduce(.Or, b0 | b1)) repairColumns(weights_ptr, tokens_ptr, token_len, 3, 0, 3, output_ptr);
    return 3;
}

inline fn exactD4(comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, rows: usize, output_ptr: [*]f32) usize {
    @setFloatMode(.strict);
    const div = Div4.init(token_len);
    var t0 = D4.splat(0);
    for (tokens_ptr[0..token_len]) |token| {
        if (check_rows and token >= rows) return 0;
        t0 += load4F64((weights_ptr + @as(usize, token) * 4)[0..4]);
    }
    const bad = roundStore4(false, t0, div, output_ptr[0..4]);
    if (@reduce(.Or, bad)) repairColumns(weights_ptr, tokens_ptr, token_len, 4, 0, 4, output_ptr);
    return 4;
}

inline fn exact8(comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, rows: usize, output_ptr: [*]f32) usize {
    @setFloatMode(.strict);
    const div = Div4.init(token_len);
    var t0 = D4.splat(0);
    var t1 = D4.splat(0);
    for (tokens_ptr[0..token_len]) |token| {
        if (check_rows and token >= rows) return 0;
        accumulate8InOrder(&t0, &t1, (weights_ptr + @as(usize, token) * 8)[0..8]);
    }
    const bad = roundStore8(false, false, t0, t1, div, output_ptr[0..8]);
    if (@reduce(.Or, bad)) repairColumns(weights_ptr, tokens_ptr, token_len, 8, 0, 8, output_ptr);
    return 8;
}

inline fn overlapD4(comptime n_vecs: usize, comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, rows: usize, output_ptr: [*]f32) usize {
    @setFloatMode(.strict);
    const div = Div4.init(token_len);
    const tail = width - 4;
    const last_base = weights_ptr + tail;
    var totals: [n_vecs]D4.V = @splat(D4.splat(0));
    for (tokens_ptr[0..token_len]) |token| {
        if (check_rows and token >= rows) return 0;
        const row_off = @as(usize, token) * width;
        const base = weights_ptr + row_off;
        inline for (0..n_vecs - 1) |k| totals[k] += load4F64((base + k * 4)[0..4]);
        totals[n_vecs - 1] += load4F64((last_base + row_off)[0..4]);
    }
    var any_nan = roundStore4(false, totals[0], div, output_ptr[0..4]);
    inline for (1..n_vecs - 1) |k| any_nan = any_nan | roundStore4(false, totals[k], div, (output_ptr + k * 4)[0..4]);
    any_nan = any_nan | roundStore4(false, totals[n_vecs - 1], div, (output_ptr + tail)[0..4]);
    if (@reduce(.Or, any_nan)) repairColumns(weights_ptr, tokens_ptr, token_len, width, 0, width, output_ptr);
    return width;
}

inline fn width33(comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, rows: usize, output_ptr: [*]f32) usize {
    @setFloatMode(.strict);
    const div = Div4.init(token_len);
    var pairs: [8]D4.V = @splat(D4.splat(0));
    var col32: f64 = 0;
    var i: usize = 0;
    while (i + 1 < token_len) : (i += 2) {
        const a = tokens_ptr[i];
        const b = tokens_ptr[i + 1];
        if (check_rows and @max(a, b) >= rows) return 0;
        const r0 = weights_ptr + @as(usize, a) * 33;
        inline for (0..4) |g| accumulate8EvenOdd(&pairs[g * 2], &pairs[g * 2 + 1], (r0 + g * 8)[0..8]);
        col32 += decodeWord(r0[32]);
        const r1 = weights_ptr + @as(usize, b) * 33;
        inline for (0..4) |g| accumulate8EvenOdd(&pairs[g * 2], &pairs[g * 2 + 1], (r1 + g * 8)[0..8]);
        col32 += decodeWord(r1[32]);
    }
    if (i < token_len) {
        const a = tokens_ptr[i];
        if (check_rows and a >= rows) return 0;
        const r0 = weights_ptr + @as(usize, a) * 33;
        inline for (0..4) |g| accumulate8EvenOdd(&pairs[g * 2], &pairs[g * 2 + 1], (r0 + g * 8)[0..8]);
        col32 += decodeWord(r0[32]);
    }
    var any_nan = roundStore8(false, true, pairs[0], pairs[1], div, output_ptr[0..8]);
    inline for (1..4) |g| any_nan = any_nan | roundStore8(false, true, pairs[g * 2], pairs[g * 2 + 1], div, (output_ptr + g * 8)[0..8]);
    const bad32 = roundStoreScalar(false, col32, div, &output_ptr[32]);
    if (@reduce(.Or, any_nan) or bad32) repairColumns(weights_ptr, tokens_ptr, token_len, 33, 0, 33, output_ptr);
    return 33;
}

inline fn shortPairsPlus4(comptime n_pairs: usize, comptime even_odd: bool, comptime unroll2: bool, comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, rows: usize, output_ptr: [*]f32) usize {
    @setFloatMode(.strict);
    const div = Div4.init(token_len);
    const tail = width - 4;
    const last_base = weights_ptr + tail;
    var pairs: [n_pairs * 2]D4.V = @splat(D4.splat(0));
    var tail_acc = D4.splat(0);
    if (comptime unroll2) {
        var i: usize = 0;
        while (i + 1 < token_len) : (i += 2) {
            const a = tokens_ptr[i];
            const b = tokens_ptr[i + 1];
            if (check_rows and @max(a, b) >= rows) return 0;
            const off0 = @as(usize, a) * width;
            const base0 = weights_ptr + off0;
            inline for (0..n_pairs) |g| {
                if (comptime even_odd) accumulate8EvenOdd(&pairs[g * 2], &pairs[g * 2 + 1], (base0 + g * 8)[0..8]) else accumulate8InOrder(&pairs[g * 2], &pairs[g * 2 + 1], (base0 + g * 8)[0..8]);
            }
            tail_acc += load4F64((last_base + off0)[0..4]);
            const off1 = @as(usize, b) * width;
            const base1 = weights_ptr + off1;
            inline for (0..n_pairs) |g| {
                if (comptime even_odd) accumulate8EvenOdd(&pairs[g * 2], &pairs[g * 2 + 1], (base1 + g * 8)[0..8]) else accumulate8InOrder(&pairs[g * 2], &pairs[g * 2 + 1], (base1 + g * 8)[0..8]);
            }
            tail_acc += load4F64((last_base + off1)[0..4]);
        }
        if (i < token_len) {
            const token = tokens_ptr[i];
            if (check_rows and token >= rows) return 0;
            const off0 = @as(usize, token) * width;
            const base0 = weights_ptr + off0;
            inline for (0..n_pairs) |g| {
                if (comptime even_odd) accumulate8EvenOdd(&pairs[g * 2], &pairs[g * 2 + 1], (base0 + g * 8)[0..8]) else accumulate8InOrder(&pairs[g * 2], &pairs[g * 2 + 1], (base0 + g * 8)[0..8]);
            }
            tail_acc += load4F64((last_base + off0)[0..4]);
        }
    } else {
        for (tokens_ptr[0..token_len]) |token| {
            if (check_rows and token >= rows) return 0;
            const off0 = @as(usize, token) * width;
            const base0 = weights_ptr + off0;
            inline for (0..n_pairs) |g| {
                if (comptime even_odd) accumulate8EvenOdd(&pairs[g * 2], &pairs[g * 2 + 1], (base0 + g * 8)[0..8]) else accumulate8InOrder(&pairs[g * 2], &pairs[g * 2 + 1], (base0 + g * 8)[0..8]);
            }
            tail_acc += load4F64((last_base + off0)[0..4]);
        }
    }
    var any_nan = roundStore8(false, even_odd, pairs[0], pairs[1], div, output_ptr[0..8]);
    inline for (1..n_pairs) |g| any_nan = any_nan | roundStore8(false, even_odd, pairs[g * 2], pairs[g * 2 + 1], div, (output_ptr + g * 8)[0..8]);
    any_nan = any_nan | roundStore4(false, tail_acc, div, (output_ptr + tail)[0..4]);
    if (@reduce(.Or, any_nan)) repairColumns(weights_ptr, tokens_ptr, token_len, width, 0, width, output_ptr);
    return width;
}

inline fn shortOverlapPairs(comptime n_pairs: usize, comptime even_odd: bool, comptime unroll2: bool, comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, rows: usize, output_ptr: [*]f32) usize {
    @setFloatMode(.strict);
    const div = Div4.init(token_len);
    const tail = width - 8;
    const last_base = weights_ptr + tail;
    var pairs: [n_pairs * 2]D4.V = @splat(D4.splat(0));
    if (comptime unroll2) {
        var i: usize = 0;
        while (i + 1 < token_len) : (i += 2) {
            const a = tokens_ptr[i];
            const b = tokens_ptr[i + 1];
            if (check_rows and @max(a, b) >= rows) return 0;
            const off0 = @as(usize, a) * width;
            const base0 = weights_ptr + off0;
            inline for (0..n_pairs - 1) |g| {
                if (comptime even_odd) accumulate8EvenOdd(&pairs[g * 2], &pairs[g * 2 + 1], (base0 + g * 8)[0..8]) else accumulate8InOrder(&pairs[g * 2], &pairs[g * 2 + 1], (base0 + g * 8)[0..8]);
            }
            if (comptime even_odd) accumulate8EvenOdd(&pairs[(n_pairs - 1) * 2], &pairs[(n_pairs - 1) * 2 + 1], (last_base + off0)[0..8]) else accumulate8InOrder(&pairs[(n_pairs - 1) * 2], &pairs[(n_pairs - 1) * 2 + 1], (last_base + off0)[0..8]);
            const off1 = @as(usize, b) * width;
            const base1 = weights_ptr + off1;
            inline for (0..n_pairs - 1) |g| {
                if (comptime even_odd) accumulate8EvenOdd(&pairs[g * 2], &pairs[g * 2 + 1], (base1 + g * 8)[0..8]) else accumulate8InOrder(&pairs[g * 2], &pairs[g * 2 + 1], (base1 + g * 8)[0..8]);
            }
            if (comptime even_odd) accumulate8EvenOdd(&pairs[(n_pairs - 1) * 2], &pairs[(n_pairs - 1) * 2 + 1], (last_base + off1)[0..8]) else accumulate8InOrder(&pairs[(n_pairs - 1) * 2], &pairs[(n_pairs - 1) * 2 + 1], (last_base + off1)[0..8]);
        }
        if (i < token_len) {
            const token = tokens_ptr[i];
            if (check_rows and token >= rows) return 0;
            const off0 = @as(usize, token) * width;
            const base0 = weights_ptr + off0;
            inline for (0..n_pairs - 1) |g| {
                if (comptime even_odd) accumulate8EvenOdd(&pairs[g * 2], &pairs[g * 2 + 1], (base0 + g * 8)[0..8]) else accumulate8InOrder(&pairs[g * 2], &pairs[g * 2 + 1], (base0 + g * 8)[0..8]);
            }
            if (comptime even_odd) accumulate8EvenOdd(&pairs[(n_pairs - 1) * 2], &pairs[(n_pairs - 1) * 2 + 1], (last_base + off0)[0..8]) else accumulate8InOrder(&pairs[(n_pairs - 1) * 2], &pairs[(n_pairs - 1) * 2 + 1], (last_base + off0)[0..8]);
        }
    } else {
        for (tokens_ptr[0..token_len]) |token| {
            if (check_rows and token >= rows) return 0;
            const off0 = @as(usize, token) * width;
            const base0 = weights_ptr + off0;
            inline for (0..n_pairs - 1) |g| {
                if (comptime even_odd) accumulate8EvenOdd(&pairs[g * 2], &pairs[g * 2 + 1], (base0 + g * 8)[0..8]) else accumulate8InOrder(&pairs[g * 2], &pairs[g * 2 + 1], (base0 + g * 8)[0..8]);
            }
            if (comptime even_odd) accumulate8EvenOdd(&pairs[(n_pairs - 1) * 2], &pairs[(n_pairs - 1) * 2 + 1], (last_base + off0)[0..8]) else accumulate8InOrder(&pairs[(n_pairs - 1) * 2], &pairs[(n_pairs - 1) * 2 + 1], (last_base + off0)[0..8]);
        }
    }
    var any_nan = roundStore8(false, even_odd, pairs[0], pairs[1], div, output_ptr[0..8]);
    inline for (1..n_pairs - 1) |g| any_nan = any_nan | roundStore8(false, even_odd, pairs[g * 2], pairs[g * 2 + 1], div, (output_ptr + g * 8)[0..8]);
    any_nan = any_nan | roundStore8(false, even_odd, pairs[(n_pairs - 1) * 2], pairs[(n_pairs - 1) * 2 + 1], div, (output_ptr + tail)[0..8]);
    if (@reduce(.Or, any_nan)) repairColumns(weights_ptr, tokens_ptr, token_len, width, 0, width, output_ptr);
    return width;
}

pub noinline fn repairColumns(weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, offset: usize, len: usize, output_ptr: [*]f32) void {
    @setFloatMode(.strict);
    const tokens = tokens_ptr[0..token_len];
    const count = countToF64(token_len);
    for (offset..offset + len) |column| {
        var total: f64 = 0;
        for (tokens) |token| {
            const bits: u32 = @as(u32, weights_ptr[@as(usize, token) * width + column]) << 16;
            if (total == total) total += @as(f32, @bitCast(bits));
        }
        const mean: f32 = @floatCast(total / count);
        const bits: u32 = @bitCast(mean);
        output_ptr[column] = @bitCast((bits +% 0x7fff +% ((bits >> 16) & 1)) & 0xffff0000);
    }
}
