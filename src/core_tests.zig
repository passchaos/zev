const std = @import("std");
const z = @import("root.zig");

noinline fn checkIntegerExtrema(comptime T: type) !void {
    const U = @Int(.unsigned, @bitSizeOf(T));
    var words: [165]T = undefined;
    for (&words, 0..) |*word, i| word.* = @bitCast(@as(U, @truncate(@as(u64, i) *% 0x9e37_79b9_21a3_cdef)));
    words[164] = std.math.maxInt(T);
    words[163] = std.math.minInt(T);
    std.mem.doNotOptimizeAway(&words);
    for (0..4) |offset| {
        try std.testing.expect(z.minMaxInt(T, words[offset..][0..0]) == null);
        for (1..words.len - offset + 1) |len| {
            const src = words[offset..][0..len];
            var minimum = src[0];
            var maximum = minimum;
            for (src[1..]) |value| {
                minimum = @min(minimum, value);
                maximum = @max(maximum, value);
            }
            const extrema = z.minMaxInt(T, src).?;
            try std.testing.expectEqual(minimum, extrema.minimum);
            try std.testing.expectEqual(maximum, extrema.maximum);
        }
    }
}

test "integer extrema match a single scalar pass for every boundary length" {
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64 }) |T| try checkIntegerExtrema(T);
    const known = comptime z.minMaxInt(i32, &.{ 4, -2, 3, -1, 1, 0, 8, 9, -40 }).?;
    try std.testing.expectEqual(@as(i32, -40), known.minimum);
    try std.testing.expectEqual(@as(i32, 9), known.maximum);
}
const expect = std.testing.expect;
const equal = std.testing.expectEqual;
const slices = std.testing.expectEqualSlices;

fn starts(comptime D: type, x: D.V) D.Mask {
    return D.ne(x & D.splat(0xc0), D.splat(0x80));
}
fn even(comptime D: type, x: D.V) D.Mask {
    return D.eq(x & D.splat(1), D.splat(0));
}
fn all(comptime D: type, _: D.V) D.Mask {
    return D.Mask.splat(true);
}
fn none(comptime D: type, _: D.V) D.Mask {
    return D.Mask.splat(false);
}
fn twice(comptime D: type, x: D.V) D.V {
    return x *% D.splat(2);
}
fn satAdd(comptime D: type, a: D.V, b: D.V) D.V {
    return a +| b;
}

test "Block width is measured in elements and respects native bounds" {
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64, f32, f64 }) |T| {
        const D = z.Block(T, .native);
        try expect(D.N >= 1 and D.N & (D.N - 1) == 0);
        try expect(D.N * @bitSizeOf(T) <= 512);
        try expect(D.N <= (std.simd.suggestVectorLength(T) orelse 1));
        try equal(@as(usize, 1), z.Block(T, .{ .cap = 1 }).N);
        try expect(z.Block(T, .{ .cap = 3 }).N <= 2);
        try equal(@as(usize, 64), z.Block(T, .{ .fixed = 64 }).N);
    }
    const D = z.Block(u16, .{ .fixed = 8 });
    try equal(@as(usize, 8), D.rebind(f64).N);
    try equal(@as(usize, 4), D.repartition(u32).N);
    try expect(D.Mask != D.rebind(u32).Mask);
}

test "mask bit order Boolean operations and selection" {
    inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |n| {
        const D = z.Block(u8, .{ .fixed = n });
        const limit: u64 = if (n == 64) std.math.maxInt(u64) else (@as(u64, 1) << n) - 1;
        const a = D.Mask.fromBits(0xaaaaaaaaaaaaaaaa);
        const b = D.Mask.fromBits(0x0f0f0f0f0f0f0f0f);
        try equal(@as(u64, 0xaaaaaaaaaaaaaaaa) & limit, a.toBits());
        try equal(a.toBits() & b.toBits(), a.andWith(b).toBits());
        try equal(a.toBits() | b.toBits(), a.orWith(b).toBits());
        try equal(a.toBits() ^ b.toBits(), a.xorWith(b).toBits());
        try equal(a.toBits() ^ limit, a.invert().toBits());
        try equal(@as(usize, @popCount(a.toBits())), a.count());
        try equal(@as(?usize, if (n == 1) null else 1), a.first());
        try expect(D.Mask.splat(true).all());
        try expect(!D.Mask.splat(false).any());
        const selected: [n]u8 = a.select(D.splat(9), D.splat(3));
        for (selected, 0..) |v, i| try equal(@as(u8, if (i % 2 == 0) 3 else 9), v);
    }
}

test "byte mask bitmaps and vector comparisons agree on individual lanes" {
    inline for (.{ i8, u8 }) |T| {
        inline for (.{ 8, 16, 32 }) |n| try checkMaskBitmaps(T, n);
    }
}

test "dword mask bitmaps and vector comparisons agree on individual lanes" {
    inline for (.{ i32, u32, f32 }) |T| try checkMaskBitmaps(T, 8);
}

test "qword mask bitmaps and vector comparisons agree on individual lanes" {
    inline for (.{ i64, u64, f64 }) |T| try checkMaskBitmaps(T, 4);
}

fn checkMaskBitmaps(comptime T: type, comptime n: usize) !void {
    const D = z.Block(T, .{ .fixed = n });
    for (0..n) |selected| {
        const bit = @as(u64, 1) << @intCast(selected);
        const outside = @as(u64, std.math.maxInt(u64)) << n;
        const from_bits = D.Mask.fromBits(outside | bit);
        var values: [n]T = @splat(0);
        values[selected] = 1;
        std.mem.doNotOptimizeAway(&values);
        const from_compare = D.gt(D.load(&values), D.splat(0));
        try equal(bit, from_compare.toBits());
        try equal(bit, from_bits.toBits());
        const lanes: [n]bool = from_bits.lanes;
        for (lanes, 0..) |active, i| try equal(i == selected, active);
    }
}

test "all widths tails exact writes and element-aligned loads" {
    inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |n| {
        const D = z.Block(u32, .{ .fixed = n });
        var input: [193]u32 = undefined;
        for (&input, 0..) |*p, i| p.* = @intCast(i * 3);
        var output: [193]u32 = undefined;
        for (0..n * 2 + 1) |len| {
            @memset(&output, 0xdeadbeef);
            var chunks = D.chunks(len);
            while (chunks.full()) |chunk| chunk.store(output[1..], chunk.load(input[1..]) + D.splat(1));
            if (chunks.tail()) |tail| {
                try equal(len % n, tail.len);
                const value = tail.loadOr(input[1..], 999);
                const active: [n]bool = tail.active().lanes;
                const scalars: [n]u32 = value;
                for (0..n) |i| {
                    try equal(i < tail.len, active[i]);
                    try equal(if (i < tail.len) input[1 + tail.offset + i] else 999, scalars[i]);
                }
                tail.store(output[1..], value + D.splat(1));
            }
            try expect(chunks.full() == null);
            try expect(chunks.tail() == null);
            for (0..len) |i| try equal(input[1 + i] + 1, output[1 + i]);
            try equal(@as(u32, 0xdeadbeef), output[0]);
            for (output[1 + len ..]) |v| try equal(@as(u32, 0xdeadbeef), v);
        }
    }
}

test "chunk iterator copy owns no pointers to its previous state" {
    const D = z.Block(u8, .{ .fixed = 4 });
    var original = D.chunks(11);
    _ = original.full().?;
    var copy = original;
    try equal(@as(usize, 4), original.full().?.offset);
    try equal(@as(usize, 4), copy.full().?.offset);
    try equal(@as(usize, 8), copy.tail().?.offset);
    try equal(@as(usize, 3), original.tail().?.len);
}

test "gather inactive indices never access memory and scatter duplicates are ordered" {
    const D = z.Block(u32, .{ .fixed = 4 });
    const input = [_]u32{ 11, 22, 33 };
    const indices: D.Indices = .{ 2, std.math.maxInt(usize), 0, std.math.maxInt(usize) };
    const result: [4]u32 = D.gather(&input, indices, D.Mask.fromBits(0b0101), 99);
    try slices(u32, &.{ 33, 99, 11, 99 }, &result);
    const empty: [4]u32 = D.gather(&.{}, @splat(std.math.maxInt(usize)), D.Mask.splat(false), 77);
    try slices(u32, &.{ 77, 77, 77, 77 }, &empty);
    var output = [_]u32{ 10, 20, 30 };
    D.scatter(&output, .{ 1, 1, std.math.maxInt(usize), 1 }, D.Mask.fromBits(0b1011), .{ 1, 2, 3, 4 });
    try slices(u32, &.{ 10, 4, 30 }, &output);
    D.scatter(output[0..0], @splat(std.math.maxInt(usize)), D.Mask.splat(false), D.splat(9));
}

/// Only instantiated on targets that expose the explicit 32-bit offset entry.
fn explicitNarrowGather(comptime T: type, comptime N: usize, input: *const [N]T, fill: T, bits: u64) !void {
    const D = z.Block(T, .{ .fixed = N });
    var indices: @Vector(N, u32) = undefined;
    inline for (0..N) |i| indices[i] = @intCast(N - 1 - i);
    const got: [N]T = D.gatherAvx2(input, indices, D.Mask.fromBits(bits), fill);
    var want: [N]T = @splat(fill);
    inline for (0..N) |i| {
        if (bits & (@as(u64, 1) << i) != 0) want[i] = input[N - 1 - i];
    }
    try slices(T, &want, &got);
}

test "gather covers 64-bit lanes, wider vectors, and the explicit 32-bit offsets" {
    // Eight 32-bit lanes: the AVX2 wide chunk when available, scalar elsewhere.
    {
        const D = z.Block(u32, .{ .fixed = 8 });
        const input = [_]u32{ 10, 20, 30, 40, 50, 60, 70, 80 };
        var indices: D.Indices = undefined;
        inline for (0..8) |i| indices[i] = 7 - i;
        const got: [8]u32 = D.gather(&input, indices, D.Mask.splat(true), 9);
        try slices(u32, &.{ 80, 70, 60, 50, 40, 30, 20, 10 }, &got);
        const masked: [8]u32 = D.gather(&input, indices, D.Mask.fromBits(0b1000_0001), 9);
        try slices(u32, &.{ 80, 9, 9, 9, 9, 9, 9, 10 }, &masked);
        if (comptime z.Block(u32, .{ .fixed = 8 }).gather_avx2_supported)
            try explicitNarrowGather(u32, 8, &input, 9, 0b0100_0010);
    }
    // Four 64-bit lanes exercise the qword gather and signedness-independent bits.
    {
        const D = z.Block(i64, .{ .fixed = 4 });
        const input = [_]i64{ -1, std.math.minInt(i64), std.math.maxInt(i64), 0 };
        const indices: D.Indices = .{ 2, std.math.maxInt(usize), 1, 0 };
        const got: [4]i64 = D.gather(&input, indices, D.Mask.fromBits(0b1101), -7);
        try slices(i64, &.{ std.math.maxInt(i64), -7, std.math.minInt(i64), -1 }, &got);
        if (comptime z.Block(i64, .{ .fixed = 4 }).gather_avx2_supported)
            try explicitNarrowGather(i64, 4, &input, -7, 0b1101);
    }
    // Two-lane doubles preserve NaN and signed-zero payload bits.
    {
        const D = z.Block(f64, .{ .fixed = 2 });
        const input = [_]f64{ -0.0, @bitCast(@as(u64, 0x7ff0_0000_0000_0001)) };
        const got: [2]f64 = D.gather(&input, .{ 1, 0 }, D.Mask.splat(true), 3.5);
        const want: [2]u64 = .{ 0x7ff0_0000_0000_0001, 0x8000_0000_0000_0000 };
        try slices(u64, &want, @as(*const [2]u64, @ptrCast(&got)));
    }
    // Sixteen 32-bit lanes split into two gathers and stay exact at the seam.
    {
        const D = z.Block(u32, .{ .fixed = 16 });
        var input: [16]u32 = undefined;
        for (&input, 0..) |*slot, i| slot.* = @intCast(i * 3);
        var indices: D.Indices = undefined;
        inline for (0..16) |i| indices[i] = 15 - i;
        const got: [16]u32 = D.gather(&input, indices, D.Mask.splat(true), 0);
        var wake: [16]u32 = undefined;
        for (&wake, 0..) |*slot, i| slot.* = @intCast((15 - i) * 3);
        try slices(u32, &wake, &got);
    }
}

test "gather falls back to scalar when the source cannot be narrowed to 32-bit offsets" {
    if (comptime @import("builtin").cpu.arch != .x86_64) return error.SkipZigTest;
    const D = z.Block(u32, .{ .fixed = 4 });
    // A slice of max_elements elements or more keeps the portable per-lane path,
    // so a zero-length live window still resolves every inactive lane to fill.
    const got: [4]u32 = D.gather(&.{}, @splat(std.math.maxInt(usize)), D.Mask.splat(false), 5);
    try slices(u32, &.{ 5, 5, 5, 5 }, &got);
}

test "compressStore preserves order and writes only matching elements" {
    const D = z.Block(u8, .{ .fixed = 8 });
    var output: [10]u8 = @splat(99);
    const count = D.compressStore(output[1..], D.Mask.fromBits(0b10100101), .{ 10, 11, 12, 13, 14, 15, 16, 17 });
    try equal(@as(usize, 4), count);
    try slices(u8, &.{ 99, 10, 12, 15, 17, 99, 99, 99, 99, 99 }, &output);
    try equal(@as(usize, 0), D.compressStore(output[0..0], D.Mask.splat(false), D.splat(1)));
}

test "explicit widening saturating truncating and bit conversions" {
    const D = z.Block(i16, .{ .fixed = 4 });
    const value: D.V = .{ -129, -128, 127, 256 };
    const widened: [4]i32 = D.widen(i32, value);
    try slices(i32, &.{ -129, -128, 127, 256 }, &widened);
    const saturated: [4]i8 = D.narrowSat(i8, value);
    try slices(i8, &.{ -128, -128, 127, 127 }, &saturated);
    const unsigned: [4]u8 = D.narrowSat(u8, value);
    try slices(u8, &.{ 0, 0, 127, 255 }, &unsigned);
    const wrapped: [4]u8 = D.narrowWrap(u8, value);
    try slices(u8, &.{ 127, 128, 127, 0 }, &wrapped);
    const F = z.Block(f32, .{ .fixed = 2 });
    const floats: F.V = .{ -0.0, @bitCast(@as(u32, 0x7fc12345)) };
    const bits: [2]u32 = F.bitReinterpret(u32, floats);
    try slices(u32, &.{ 0x80000000, 0x7fc12345 }, &bits);
    const reversed: [4]i16 = D.shuffle(value, .{ 3, 2, 1, 0 });
    try slices(i16, &.{ 256, 127, -128, -129 }, &reversed);
}

test "countIf and findFirst match scalar oracle at every offset and tail" {
    var input: [257]u8 = undefined;
    for (&input, 0..) |*p, i| p.* = @truncate(i * 37);
    for (0..64) |offset| {
        for (0..130) |len| {
            const src = input[offset..][0..len];
            var count: usize = 0;
            var first: ?usize = null;
            for (src, 0..) |v, i| if (v < 128 or v >= 192) {
                count += 1;
                if (first == null) first = i;
            };
            try equal(count, z.countIf(u8, src, starts));
            try equal(first, z.findFirst(u8, src, starts));
        }
    }
    try equal(@as(usize, 10), z.countIf(u8, "Zig 和 SIMD", starts));
}

test "map and zip exact alias tails and preflight length failure" {
    var input: [65]u8 = undefined;
    for (&input, 0..) |*p, i| p.* = @intCast(i * 3);
    for (0..66) |len| {
        var output = input;
        try z.map(u8, output[0..len], output[0..len], twice);
        for (0..len) |i| try equal(input[i] *% 2, output[i]);
        try slices(u8, input[len..], output[len..]);
        output = input;
        try z.zip(u8, output[0..len], input[0..len], output[0..len], satAdd);
        for (0..len) |i| try equal(input[i] +| input[i], output[i]);
        try slices(u8, input[len..], output[len..]);
    }
    var untouched: [65]u8 = @splat(77);
    try std.testing.expectError(error.LengthMismatch, z.map(u8, &input, untouched[0..64], twice));
    try std.testing.expectError(error.LengthMismatch, z.zip(u8, &input, input[0..64], &untouched, satAdd));
    for (untouched) |v| try equal(@as(u8, 77), v);
}

test "filterInto matches scalar consumed boundary for every output capacity" {
    var input: [65]u8 = undefined;
    for (&input, 0..) |*p, i| p.* = @intCast(i);
    for (0..66) |len| {
        for (0..len + 1) |cap| {
            var output: [67]u8 = @splat(99);
            var expected: [65]u8 = undefined;
            var consumed: usize = 0;
            var written: usize = 0;
            for (input[0..len]) |value| {
                if (value % 2 == 0) {
                    if (written == cap) break;
                    expected[written] = value;
                    written += 1;
                }
                consumed += 1;
            }
            const result = z.filterInto(u8, input[0..len], output[1..][0..cap], even);
            try equal(z.FilterResult{ .consumed = consumed, .written = written }, result);
            try slices(u8, expected[0..written], output[1..][0..written]);
            try equal(@as(u8, 99), output[0]);
            for (output[1 + written ..]) |v| try equal(@as(u8, 99), v);
        }
        var empty: [0]u8 = .{};
        try equal(z.FilterResult{ .consumed = len, .written = 0 }, z.filterInto(u8, input[0..len], &empty, none));
    }
}

test "filterInto retries consume each selected value exactly once" {
    const input = [_]u8{ 1, 2, 3, 4, 5, 6, 7, 8, 9 };
    var output: [4]u8 = undefined;
    var consumed: usize = 0;
    var written: usize = 0;
    while (consumed != input.len) {
        var one: [1]u8 = undefined;
        const result = z.filterInto(u8, input[consumed..], &one, even);
        try expect(result.consumed > 0);
        if (result.written != 0) {
            output[written] = one[0];
            written += 1;
        }
        consumed += result.consumed;
    }
    try slices(u8, &.{ 2, 4, 6, 8 }, output[0..written]);
    var empty: [0]u8 = .{};
    try equal(z.FilterResult{ .consumed = 0, .written = 0 }, z.filterInto(u8, &input, &empty, all));
}

fn referenceTree(comptime T: type, values: []const T) T {
    var scratch: [129]T = undefined;
    @memcpy(scratch[0..values.len], values);
    var len = values.len;
    if (len == 0) return 0;
    while (len > 1) {
        var read: usize = 0;
        var write: usize = 0;
        while (read + 1 < len) : (read += 2) {
            scratch[write] = scratch[read] + scratch[read + 1];
            write += 1;
        }
        if (read != len) {
            scratch[write] = scratch[read];
            write += 1;
        }
        len = write;
    }
    return scratch[0];
}

fn expectFloatBits(comptime T: type, expected: T, actual: T, mode: []const u8, length: usize) !void {
    const Bits = @Int(.unsigned, @bitSizeOf(T));
    const expected_bits: Bits = @bitCast(expected);
    const actual_bits: Bits = @bitCast(actual);
    if (expected_bits != actual_bits) std.debug.print("float sum type={s} mode={s} length={d} expected=0x{x} found=0x{x}\n", .{ @typeName(T), mode, length, expected_bits, actual_bits });
    try equal(expected_bits, actual_bits);
}

test "floating sums reproduce specified order for every odd and even length" {
    inline for (.{ f32, f64 }) |T| {
        const Bits = @Int(.unsigned, @bitSizeOf(T));
        var values: [129]T = undefined;
        for (&values, 0..) |*p, i| p.* = switch (i % 4) {
            0 => 1.0e20,
            1 => 1,
            2 => -1.0e20,
            else => 3,
        };
        for (0..130) |len| {
            var ordered: T = 0;
            for (values[0..len]) |v| ordered += v;
            try expectFloatBits(T, ordered, z.sumOrdered(T, values[0..len]), "ordered", len);
            try expectFloatBits(T, referenceTree(T, values[0..len]), z.sumTree(T, values[0..len]), "tree", len);
        }
        try expectFloatBits(T, 0, z.sumOrdered(T, &.{}), "ordered-empty", 0);
        try expectFloatBits(T, 0, z.sumTree(T, &.{}), "tree-empty", 0);
        try expectFloatBits(T, 0, z.sumOrdered(T, &.{-0.0}), "ordered-zero", 1);
        try expectFloatBits(T, -0.0, z.sumTree(T, &.{-0.0}), "tree-zero", 1);
        try expect(std.math.isNan(z.sumOrdered(T, &.{ std.math.inf(T), -std.math.inf(T) })));
        try expect(std.math.isNan(z.sumTree(T, &.{std.math.nan(T)})));
        const smallest: T = @bitCast(@as(Bits, 1));
        const expected_smallest: T = @bitCast(@as(Bits, 2));
        try expectFloatBits(T, expected_smallest, z.sumOrdered(T, &.{ smallest, smallest }), "ordered-subnormal", 2);
        try expectFloatBits(T, expected_smallest, z.sumTree(T, &.{ smallest, smallest }), "tree-subnormal", 2);
    }
}

test "integer sums declare accumulator and overflow semantics" {
    try equal(@as(u64, 600), z.sumOrderedAs(u8, u64, &.{ 200, 200, 200 }, .checked));
    try equal(@as(u8, 88), z.sumOrderedAs(u8, u8, &.{ 200, 200, 200 }, .wrapping));
    try equal(@as(u8, 255), z.sumTreeAs(u8, u8, &.{ 200, 200, 200 }, .saturating));
    // Saturation is non-associative; each named sum keeps its promised ordering.
    try equal(@as(i8, 7), z.sumOrderedAs(i8, i8, &.{ 120, 120, -120 }, .saturating));
    try equal(@as(i8, 7), z.sumTreeAs(i8, i8, &.{ 120, 120, -120 }, .saturating));
    try equal(@as(i8, -113), z.sumOrderedAs(i8, i8, &.{ 120, 120, -120, -120 }, .saturating));
    try equal(@as(i8, -1), z.sumTreeAs(i8, i8, &.{ 120, 120, -120, -120 }, .saturating));
}

test "floating comparisons preserve unordered and signed-zero semantics" {
    inline for (.{ f32, f64 }) |T| {
        const D = z.Block(T, .{ .fixed = 4 });
        const a: D.V = .{ std.math.nan(T), -0.0, -std.math.inf(T), std.math.inf(T) };
        const b: D.V = .{ 1, 0.0, -std.math.inf(T), 1 };
        try equal(@as(u64, 0b0110), D.eq(a, b).toBits());
        try equal(@as(u64, 0b1001), D.ne(a, b).toBits());
        try equal(@as(u64, 0), D.lt(a, b).toBits());
        try equal(@as(u64, 0b0110), D.le(a, b).toBits());
        try equal(@as(u64, 0b1000), D.gt(a, b).toBits());
        try equal(@as(u64, 0b1110), D.ge(a, b).toBits());
    }
}

test "unsigned vector lt and gt match scalar ordering across wraparound boundaries" {
    inline for (.{ u8, u16, u32 }) |T| {
        const msb: T = @as(T, 1) << (@bitSizeOf(T) - 1);
        const max: T = std.math.maxInt(T);
        const edge = [_]T{ 0, 1, msb - 1, msb, msb + 1, max - 1, max };
        inline for (.{ z.Width.native, z.Width{ .fixed = 16 / @sizeOf(T) }, z.Width{ .fixed = 32 / @sizeOf(T) } }) |W| {
            const D = z.Block(T, W);
            var a: [D.N]T = undefined;
            var b: [D.N]T = undefined;
            for (edge) |lhs| {
                for (edge, 0..) |rhs, idx| {
                    for (0..D.N) |lane| {
                        a[lane] = if ((lane & 1) == 0) lhs else edge[(lane + idx) % edge.len];
                        b[lane] = if ((lane & 1) == 0) rhs else edge[(lane * 3 + idx) % edge.len];
                    }
                    const lt_m: [D.N]bool = D.lt(a, b).lanes;
                    const gt_m: [D.N]bool = D.gt(a, b).lanes;
                    for (0..D.N) |lane| {
                        try equal(a[lane] < b[lane], lt_m[lane]);
                        try equal(a[lane] > b[lane], gt_m[lane]);
                    }
                }
            }
        }
    }
}

test "byte filterInto covers 32, 64, and 128 byte block boundaries and partial mixed capacities" {
    const pred = struct {
        fn keep(comptime D: type, values: D.V) D.Mask {
            return D.ne(values, D.splat(' ')).andWith(D.gt(values -% D.splat(9), D.splat(4)));
        }
    }.keep;
    const lengths = [_]usize{ 0, 1, 2, 3, 4, 7, 8, 15, 16, 17, 31, 32, 33, 63, 64, 65, 95, 127, 128, 129, 130, 135, 143, 255, 256, 257 };
    var src_buf: [260]u8 = undefined;
    var dst_buf: [260]u8 = undefined;
    var ref_buf: [260]u8 = undefined;
    for (lengths) |len| {
        const src = src_buf[0..len];
        for (0..4) |pat| {
            switch (pat) {
                0 => @memset(src, 'A'),
                1 => @memset(src, ' '),
                2 => {
                    @memset(src, ' ');
                    if (len > 0) src[len - 1] = 'Z';
                },
                else => {
                    for (src, 0..) |*b, i| b.* = if ((i * 7 + 3) % 5 < 2) ' ' else @as(u8, 'a') + @as(u8, @intCast(i % 26));
                },
            }
            const caps = [_]usize{ 0, 1, 2, @min(len, 7), @min(len, 31), @min(len, 64), @min(len, 128), len };
            for (caps) |cap| {
                var ref_written: usize = 0;
                var ref_consumed: usize = len;
                for (src, 0..) |v, i| {
                    if (v != ' ' and (v -% 9) >= 5) {
                        if (ref_written == cap) {
                            ref_consumed = i;
                            break;
                        }
                        ref_buf[ref_written] = v;
                        ref_written += 1;
                    }
                }
                @memset(dst_buf[0..cap], 0xCC);
                const got = z.filterInto(u8, src, dst_buf[0..cap], pred);
                try equal(ref_consumed, got.consumed);
                try equal(ref_written, got.written);
                try std.testing.expectEqualSlices(u8, ref_buf[0..ref_written], dst_buf[0..got.written]);
                for (dst_buf[got.written..cap]) |b| try equal(@as(u8, 0xCC), b);
            }
        }
    }
}

test {
    _ = @import("count_wide_tests.zig");
    _ = @import("filter_wide_tests.zig");
}

test "native vectors operate for every supported element type" {
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64, f32, f64 }) |T| {
        const D = z.Block(T, .native);
        var input: [D.N + 1]T = @splat(3);
        var output: [D.N + 1]T = @splat(99);
        const values = D.load(input[1..]);
        D.store(output[1..], D.select(D.eq(values, D.splat(3)), values + D.splat(1), D.splat(0)));
        try equal(@as(T, 99), output[0]);
        for (output[1..]) |v| try equal(@as(T, 4), v);
    }
}
