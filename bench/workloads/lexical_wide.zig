//! Wide-column ordered BF16 lexical mean used by the `.fixed = 8` workload
//! entry for wide rows (`width >= columns_per_pass`). Rows are BF16; each of
//! `width` columns accumulates its `tokens` in order in f64 and rounds to BF16
//! nearest-even.
//!
//! Structure: 32 columns per pass, eight four-lane f64 accumulators, and
//! 16-byte pair loads. One 32-bit pair word holds two BF16 words: an even
//! column's f32 image is the pair shifted left by 16, an odd column's is the
//! pair masked with `0xffff0000`. Widening therefore costs one shift and one
//! mask instead of shuffle-port unpacks, and columns return to natural order
//! once per block, after the means are formed. Row base pointers are prepared
//! once for multi-pass rows with up to 64 tokens; longer token lists or
//! single-pass rows address weights directly.
//!
//! Exact reciprocal scaling: on microarchitectures with a narrow non-pipelined
//! FP divider (such as Gracemont E-cores), eight back-to-back 256-bit `vdivpd`
//! instructions per pass saturate the FP scheduler. Instead, the hot loop
//! multiplies by `inv = 1.0 / count` (`vmulpd`) and guards the exact f64->f32
//! rounding boundary:
//!   - Every finite BF16 value is a multiple of 2^-133 and <= 3.39e38, so any
//!     non-zero sum has |total| >= 2^-133 and neither `inv` nor `total * inv`
//!     can underflow or overflow f64 (`count < 2^62`).
//!   - Thus `|total * inv - total / count| <= 2 ULP_f64` for every finite lane.
//!   - For any normal f32 result (`|q| >= 2^-126`), `f64 -> f32` rounds at bit
//!     29 of the binary64 significand (`low29 == 0x1000_0000`), so `f32(total *
//!     inv)` is bit-identical to `f32(total / count)` unless `low29` lies in
//!     `[0x0fff_fffe, 0x1000_0002]` (5 values out of 2^29, ~1e-8 probability;
//!     even exact BF16 midpoints like `k/6` have `low29 == 0` and never trigger).
//!   - At the f32 overflow edge (`0x7f7fffff` vs `0x7f800000`) and underflow
//!     edge (`0x00000000` vs `0x00000001`), both 1-ULP neighbors round to the
//!     exact same BF16 word. Non-zero f32 subnormals (`0 < |mean| < 2^-126`,
//!     where the rounding bit sits above bit 28) and NaNs are caught explicitly.
//! Any 32-column pass hitting that cold guard is recomputed by `repairExact`
//! with exact `vdivpd`, dropping to ordered scalar `repairBlock` on any lane
//! whose exact mean is NaN. Because `repairExact` re-reads the already-hot
//! pass columns rather than taking `&totals`, all eight accumulators stay in
//! registers with zero hot-path stack spills.
//!
//! Non-finite convergence: `repairBlock` skips additions once `total != total`,
//! matching `lexical_scalar.zig` and `lexical_ordered.zig` so `fixed8` and
//! `lexicalMeans` agree bit-for-bit across both `-mcpu=baseline` and
//! `-mcpu=native`.
const builtin = @import("builtin");
const std = @import("std");
const z = @import("zev");

/// Columns accumulated per pass: four eight-column blocks.
pub const columns_per_pass = 32;
/// Token lists up to this length reuse prepared row pointers on multi-pass rows.
pub const prepared_tokens = 64;
/// Smallest f64 block that benefits from the wide kernel; narrower blocks keep
/// the chunked walk in `lexical.zig`.
pub const min_lanes = 8;

const D4 = z.Block(f64, .{ .fixed = 4 });
const W8 = z.Block(u16, .{ .fixed = 8 });
const Float8 = z.Block(f32, .{ .fixed = 8 });
const Bits8 = z.Block(u32, .{ .fixed = 8 });
const I32_8 = @Vector(8, i32);
const Pair = @Vector(4, u32);
const Quad = @Vector(4, f32);
const Nan8 = @Vector(8, bool);
const shift16: @Vector(4, u5) = @splat(16);
const round16: @Vector(8, u5) = @splat(16);
const keep_high: Pair = @splat(0xffff0000);

/// In-lane shuffle packing the low 32 bits of four even f64s and four odd f64s
/// into one 8x32-bit vector (`vshufps` on x86-64, zero cross-lane traffic).
const low32_shuffle: @Vector(8, i32) = if (builtin.cpu.arch.endian() == .little)
    .{ 0, 2, -1, -3, 4, 6, -5, -7 }
else
    .{ 1, 3, -2, -4, 5, 7, -6, -8 };

/// Valid `[]const u32` slices occupy 4*n bytes, so n < 2^(bits-2) <= maxInt(isize).
/// The signed bitcast keeps this a single `vcvtsi2sd` on x86-64 without AVX-512.
inline fn countToF64(n: usize) f64 {
    return @floatFromInt(@as(isize, @bitCast(n)));
}

const x86_needs_bsf = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
    !std.Target.x86.featureSetHas(builtin.cpu.features, .bmi);

inline fn ctzNonZeroUsize(value: usize) std.math.Log2Int(usize) {
    if (!@inComptime() and comptime x86_needs_bsf) {
        return @intCast(asm ("bsfq %[v], %[out]"
            : [out] "=r" (-> usize),
            : [v] "r" (value),
        ));
    }
    return @intCast(@ctz(value));
}

/// Returns `weights_len / width` when `weights_len` is an exact multiple of
/// non-zero `width`, avoiding integer division for power-of-two widths.
pub inline fn rowCount(weights_len: usize, width: usize) ?usize {
    if (width & (width - 1) == 0) {
        if (weights_len & (width - 1) != 0) return null;
        return weights_len >> ctzNonZeroUsize(width);
    }
    if (weights_len % width != 0) return null;
    return weights_len / width;
}

inline fn accumulateWords(even: *D4.V, odd: *D4.V, words: W8.V) void {
    @setFloatMode(.strict);
    const pairs: Pair = @bitCast(words);
    // Low word of each pair: the BF16 bits of an even column, shifted into the
    // high half of a 32-bit lane so the bit pattern is its f32 image.
    even.* += @as(D4.V, @floatCast(@as(Quad, @bitCast(pairs << shift16))));
    // High word already sits in the high half; the mask drops the low word.
    odd.* += @as(D4.V, @floatCast(@as(Quad, @bitCast(pairs & keep_high))));
}

inline fn accumulateRow(even: *D4.V, odd: *D4.V, row: []const u16) void {
    accumulateWords(even, odd, W8.load(row));
}

const BlockCheck = struct {
    /// `(low29(f64) +% 0x1000_0002) & 0x1fff_ffff`: `< 5` flags an f64 lane
    /// within 2 f64 ULPs of an f32 rounding midpoint (`0x1000_0000`).
    mid_dist: Bits8.V,
    /// `(abs(f32) -% 1)`: unsigned `< 0x007f_ffff` flags a non-zero f32
    /// subnormal (`0x0000_0001..0x007f_ffff`) while keeping `+-0` (`0xffff_ffff`)
    /// and every normal/Inf (`>= 0x007f_ffff`) unflagged.
    sub_dist: Bits8.V,
    nan: Nan8,
};

/// Multiplies even/odd totals by `inv = 1.0 / count`, interleaves into natural
/// column order, rounds to BF16 nearest-even, stores eight columns, and returns
/// the guard distances for the pass-level check.
inline fn storeBlockMul(even: D4.V, odd: D4.V, inv: D4.V, dst: []f32) BlockCheck {
    @setFloatMode(.strict);
    const even_q: D4.V = even * inv;
    const odd_q: D4.V = odd * inv;
    const lo32: Bits8.V = @shuffle(u32, @as(Bits8.V, @bitCast(even_q)), @as(Bits8.V, @bitCast(odd_q)), low32_shuffle);
    const even_mean: Quad = @floatCast(even_q);
    const odd_mean: Quad = @floatCast(odd_q);
    const mean: Float8.V = @shuffle(f32, even_mean, odd_mean, @Vector(8, i32){ 0, -1, 1, -2, 2, -3, 3, -4 });
    const bits: Bits8.V = @bitCast(mean);
    const rounded = (bits +% Bits8.splat(0x7fff) +% ((bits >> round16) & Bits8.splat(1))) & Bits8.splat(0xffff0000);
    Float8.store(dst, @bitCast(rounded));
    return .{
        .mid_dist = (lo32 +% Bits8.splat(0x1000_0002)) & Bits8.splat(0x1fff_ffff),
        .sub_dist = (bits & Bits8.splat(0x7fff_ffff)) -% Bits8.splat(1),
        .nan = mean != mean,
    };
}

/// Exact-division block store used by `remainder` and `repairExact`.
inline fn storeBlockDiv(even: D4.V, odd: D4.V, count: D4.V, dst: []f32) Nan8 {
    @setFloatMode(.strict);
    const even_mean: Quad = @floatCast(even / count);
    const odd_mean: Quad = @floatCast(odd / count);
    const mean: Float8.V = @shuffle(f32, even_mean, odd_mean, @Vector(8, i32){ 0, -1, 1, -2, 2, -3, 3, -4 });
    const bits: Bits8.V = @bitCast(mean);
    const rounded = (bits +% Bits8.splat(0x7fff) +% ((bits >> round16) & Bits8.splat(1))) & Bits8.splat(0xffff0000);
    Float8.store(dst, @bitCast(rounded));
    return mean != mean;
}

/// Same for fewer than eight trailing columns; writes exactly `len`.
inline fn storeTailDiv(even: D4.V, odd: D4.V, count: D4.V, dst: []f32, len: usize) Nan8 {
    @setFloatMode(.strict);
    const even_mean: Quad = @floatCast(even / count);
    const odd_mean: Quad = @floatCast(odd / count);
    const mean: Float8.V = @shuffle(f32, even_mean, odd_mean, @Vector(8, i32){ 0, -1, 1, -2, 2, -3, 3, -4 });
    const bits: Bits8.V = @bitCast(mean);
    const rounded = (bits +% Bits8.splat(0x7fff) +% ((bits >> round16) & Bits8.splat(1))) & Bits8.splat(0xffff0000);
    const values: [8]f32 = @bitCast(rounded);
    @memcpy(dst[0..len], values[0..len]);
    return mean != mean;
}

/// Cold ordered scalar replay of `len` columns when vector accumulation
/// produced a NaN mean. Once `total` becomes NaN the remaining additions are
/// skipped so the first NaN payload wins, quieted — matching `lexical_scalar`
/// and `lexical_ordered` deterministically across baseline and native codegen.
pub noinline fn repairBlock(weights: []const u16, tokens: []const u32, width: usize, offset: usize, len: usize, output: []f32) void {
    @setFloatMode(.strict);
    const count: f64 = countToF64(tokens.len);
    for (offset..offset + len) |column| {
        var total: f64 = 0;
        for (tokens) |token| {
            const bits: u32 = @as(u32, weights[@as(usize, token) * width + column]) << 16;
            if (total == total) total += @as(f32, @bitCast(bits));
        }
        const mean: f32 = @floatCast(total / count);
        const bits: u32 = @bitCast(mean);
        output[column] = @bitCast((bits +% 0x7fff +% ((bits >> 16) & 1)) & 0xffff0000);
    }
}

/// Cold vectorized exact-division recomputation for a pass whose reciprocal
/// product landed within 2 f64 ULPs of an f32 rounding midpoint, produced a
/// non-zero f32 subnormal, or produced NaN. Only blocks with an actual NaN
/// mean drop down to `repairBlock`.
noinline fn repairExact(weights: []const u16, tokens: []const u32, width: usize, offset: usize, len: usize, output: []f32) void {
    @setFloatMode(.strict);
    const count: D4.V = @splat(countToF64(tokens.len));
    var col = offset;
    const end = offset + len;
    while (end - col >= 8) : (col += 8) {
        var even = D4.splat(0);
        var odd = D4.splat(0);
        for (tokens) |token| accumulateRow(&even, &odd, (weights.ptr + @as(usize, token) * width + col)[0..8]);
        if (@reduce(.Or, storeBlockDiv(even, odd, count, output[col..]))) {
            repairBlock(weights, tokens, width, col, 8, output);
        }
    }
    if (col < end) repairBlock(weights, tokens, width, col, end - col, output);
}

/// Exact-division eight-lane blocks for the trailing `< 32` columns of a wide row.
fn remainder(weights: []const u16, tokens: []const u32, width: usize, start: usize, output: []f32, count: D4.V) usize {
    @setFloatMode(.strict);
    var offset = start;
    while (width - offset >= 8) : (offset += 8) {
        var even = D4.splat(0);
        var odd = D4.splat(0);
        for (tokens) |token| accumulateRow(&even, &odd, (weights.ptr + @as(usize, token) * width + offset)[0..8]);
        if (@reduce(.Or, storeBlockDiv(even, odd, count, output[offset..]))) {
            @branchHint(.unlikely);
            repairBlock(weights, tokens, width, offset, 8, output);
        }
    }
    if (width - offset > 0) {
        const len = width - offset;
        const tail: W8.Tail = .{ .offset = 0, .len = len };
        var even = D4.splat(0);
        var odd = D4.splat(0);
        for (tokens) |token| {
            const row = weights[@as(usize, token) * width + offset ..];
            accumulateWords(&even, &odd, tail.loadOr(row, 0));
        }
        if (@reduce(.Or, storeTailDiv(even, odd, count, output[offset..], len))) {
            @branchHint(.unlikely);
            repairBlock(weights, tokens, width, offset, len, output);
        }
    }
    return width;
}

inline fn run(comptime prepared: bool, rows: []const [*]const u16, weights: []const u16, tokens: []const u32, width: usize, output: []f32, count_f: f64) usize {
    @setFloatMode(.strict);
    const inv: D4.V = @splat(1.0 / count_f);
    var offset: usize = 0;
    while (width - offset >= columns_per_pass) : (offset += columns_per_pass) {
        var totals: [8]D4.V = @splat(D4.splat(0));
        for (0..tokens.len) |i| {
            const base = if (prepared) rows[i] else weights.ptr + @as(usize, tokens[i]) * width;
            const row = (base + offset)[0..columns_per_pass];
            inline for (0..4) |block| {
                accumulateRow(&totals[block * 2], &totals[block * 2 + 1], row[block * 8 ..][0..8]);
            }
        }
        var min_mid: Bits8.V = Bits8.splat(0x1fff_ffff);
        var min_sub: Bits8.V = Bits8.splat(0xffff_ffff);
        var any_nan: Nan8 = @splat(false);
        inline for (0..4) |block| {
            const check = storeBlockMul(totals[block * 2], totals[block * 2 + 1], inv, output[offset + block * 8 ..]);
            min_mid = @min(min_mid, check.mid_dist);
            min_sub = @min(min_sub, check.sub_dist);
            any_nan = any_nan | check.nan;
        }
        const near_mid: Nan8 = @as(I32_8, @bitCast(min_mid)) < @as(I32_8, @splat(5));
        const has_sub: Nan8 = min_sub < Bits8.splat(0x007f_ffff);
        if (@reduce(.Or, any_nan | near_mid | has_sub)) {
            @branchHint(.unlikely);
            repairExact(weights, tokens, width, offset, columns_per_pass, output);
        }
    }
    if (offset == width) return width;
    return remainder(weights, tokens, width, offset, output, @splat(count_f));
}

/// Ordered wide mean. Returns `width` on valid input, or `0` without writing
/// any output element on invalid geometry or an out-of-range token id.
pub fn compute(weights: []const u16, tokens: []const u32, width: usize, output: []f32) usize {
    @setFloatMode(.strict);
    if (width == 0 or tokens.len == 0 or output.len < width) return 0;
    const rows = rowCount(weights.len, width) orelse return 0;
    for (tokens) |token| if (token >= rows) return 0;
    const count_f: f64 = countToF64(tokens.len);
    if (width >= columns_per_pass * 2 and tokens.len <= prepared_tokens) {
        var rows_buf: [prepared_tokens][*]const u16 = undefined;
        for (tokens, 0..) |token, i| rows_buf[i] = weights.ptr + @as(usize, token) * width;
        return run(true, rows_buf[0..tokens.len], weights, tokens, width, output, count_f);
    }
    return run(false, &.{}, weights, tokens, width, output, count_f);
}
