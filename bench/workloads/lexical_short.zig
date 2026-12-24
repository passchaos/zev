//! Short multi-column (2 <= width < 32) BF16 lexical mean kernels and shared
//! BF16/f64 micro-helpers. Uses exact in-bounds overlapping SIMD chunks so
//! every width 2..31 validates and accumulates in a single pass over tokens
//! before writing any output, with zero out-of-bounds accesses and a single
//! deferred cold NaN replay.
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

const zeros2: Words2.V = @splat(0);
const zeros4: Words4.V = @splat(0);
const zeros8: Words8.V = @splat(0);
const lo2_idx: @Vector(4, i32) = .{ -1, 0, -2, 1 };
const lo4_idx: @Vector(8, i32) = .{ -1, 0, -2, 1, -3, 2, -4, 3 };
const lo8_idx: @Vector(8, i32) = .{ -1, 0, -2, 1, -3, 2, -4, 3 };
const hi8_idx: @Vector(8, i32) = .{ -5, 4, -6, 5, -7, 6, -8, 7 };

pub inline fn countToF64(n: usize) f64 {
    // Valid []const u32 slices occupy 4*n bytes, so n < 2^(bits-2) <= maxInt(isize).
    // Signed conversion lowers to a single vcvtsi2sd on x86-64 without AVX-512.
    return @floatFromInt(@as(isize, @bitCast(n)));
}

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

pub inline fn accumulate8(lo_acc: *D4.V, hi_acc: *D4.V, words_slice: []const u16) void {
    @setFloatMode(.strict);
    const words = Words8.load(words_slice);
    const lo: Float4.V = @bitCast(@shuffle(u16, words, zeros8, lo8_idx));
    const hi: Float4.V = @bitCast(@shuffle(u16, words, zeros8, hi8_idx));
    lo_acc.* += @as(D4.V, @floatCast(lo));
    hi_acc.* += @as(D4.V, @floatCast(hi));
}

pub inline fn roundStore2(total: D2.V, count: D2.V, dst: []f32) void {
    @setFloatMode(.strict);
    const mean: Float2.V = @floatCast(total / count);
    const bits: Bits2.V = @bitCast(mean);
    const rounded = (bits +% Bits2.splat(0x7fff) +% ((bits >> @as(@Vector(2, u5), @splat(16))) & Bits2.splat(1))) & Bits2.splat(0xffff0000);
    Float2.store(dst, @bitCast(rounded));
}

pub inline fn roundStore4(total: D4.V, count: D4.V, dst: []f32) void {
    @setFloatMode(.strict);
    const mean: Float4.V = @floatCast(total / count);
    const bits: Bits4.V = @bitCast(mean);
    const rounded = (bits +% Bits4.splat(0x7fff) +% ((bits >> @as(@Vector(4, u5), @splat(16))) & Bits4.splat(1))) & Bits4.splat(0xffff0000);
    Float4.store(dst, @bitCast(rounded));
}

pub inline fn compute(comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, rows: usize, output_ptr: [*]f32) usize {
    @setFloatMode(.strict);
    if (width > 16) return mediumShort(check_rows, weights_ptr, tokens_ptr, token_len, width, rows, output_ptr);
    const count_scalar = countToF64(token_len);
    if (width <= 8) {
        if (width >= 5) return overlapD4(2, check_rows, weights_ptr, tokens_ptr, token_len, width, rows, count_scalar, output_ptr);
        if (width == 4) return exactD4(check_rows, weights_ptr, tokens_ptr, token_len, rows, count_scalar, output_ptr);
        return width2or3(check_rows, weights_ptr, tokens_ptr, token_len, width, rows, count_scalar, output_ptr);
    }
    if (width <= 12) return overlapD4(3, check_rows, weights_ptr, tokens_ptr, token_len, width, rows, count_scalar, output_ptr);
    return overlapD4(4, check_rows, weights_ptr, tokens_ptr, token_len, width, rows, count_scalar, output_ptr);
}

noinline fn mediumShort(comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, rows: usize, output_ptr: [*]f32) usize {
    @setFloatMode(.strict);
    const count_scalar = countToF64(token_len);
    if (width <= 20) return overlapD4(5, check_rows, weights_ptr, tokens_ptr, token_len, width, rows, count_scalar, output_ptr);
    if (width <= 24) return overlapD4(6, check_rows, weights_ptr, tokens_ptr, token_len, width, rows, count_scalar, output_ptr);
    if (width <= 28) return overlapD4(7, check_rows, weights_ptr, tokens_ptr, token_len, width, rows, count_scalar, output_ptr);
    return overlapD4(8, check_rows, weights_ptr, tokens_ptr, token_len, width, rows, count_scalar, output_ptr);
}

inline fn width2or3(comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, rows: usize, count_scalar: f64, output_ptr: [*]f32) usize {
    @setFloatMode(.strict);
    const count2: D2.V = @splat(count_scalar);
    const tokens = tokens_ptr[0..token_len];
    if (width == 2) {
        var t0 = D2.splat(0);
        for (tokens) |token| {
            if (check_rows and token >= rows) return 0;
            t0 += load2F64((weights_ptr + @as(usize, token) * 2)[0..2]);
        }
        roundStore2(t0, count2, output_ptr[0..2]);
        if (@reduce(.Or, t0 != t0)) repairColumns(weights_ptr, tokens_ptr, token_len, 2, 0, 2, output_ptr);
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
    roundStore2(t0, count2, output_ptr[0..2]);
    roundStore2(t1, count2, (output_ptr + 1)[0..2]);
    if (@reduce(.Or, (t0 != t0) | (t1 != t1))) repairColumns(weights_ptr, tokens_ptr, token_len, 3, 0, 3, output_ptr);
    return 3;
}

inline fn exactD4(comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, rows: usize, count_scalar: f64, output_ptr: [*]f32) usize {
    @setFloatMode(.strict);
    const count4: D4.V = @splat(count_scalar);
    var t0 = D4.splat(0);
    for (tokens_ptr[0..token_len]) |token| {
        if (check_rows and token >= rows) return 0;
        t0 += load4F64((weights_ptr + @as(usize, token) * 4)[0..4]);
    }
    roundStore4(t0, count4, output_ptr[0..4]);
    if (@reduce(.Or, t0 != t0)) repairColumns(weights_ptr, tokens_ptr, token_len, 4, 0, 4, output_ptr);
    return 4;
}

inline fn overlapD4(comptime n_vecs: usize, comptime check_rows: bool, weights_ptr: [*]const u16, tokens_ptr: [*]const u32, token_len: usize, width: usize, rows: usize, count_scalar: f64, output_ptr: [*]f32) usize {
    @setFloatMode(.strict);
    const count4: D4.V = @splat(count_scalar);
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
    inline for (0..n_vecs - 1) |k| roundStore4(totals[k], count4, (output_ptr + k * 4)[0..4]);
    roundStore4(totals[n_vecs - 1], count4, (output_ptr + tail)[0..4]);
    var any_nan = totals[0] != totals[0];
    inline for (1..n_vecs) |k| any_nan = any_nan | (totals[k] != totals[k]);
    if (@reduce(.Or, any_nan)) repairColumns(weights_ptr, tokens_ptr, token_len, width, 0, width, output_ptr);
    return width;
}

// Cold replay gives the scalar reference's first-NaN payload precedence.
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
