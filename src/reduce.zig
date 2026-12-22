const blocks = @import("block.zig");

pub const Overflow = enum { checked, wrapping, saturating };

fn requireFloat(comptime T: type) void {
    blocks.requireElement(T);
    if (@typeInfo(T) != .float) @compileError("integer sums require sumOrderedAs/sumTreeAs with explicit overflow semantics");
}

/// Starts at positive zero and adds in ascending input order.
pub fn sumOrdered(comptime T: type, src: []const T) T {
    requireFloat(T);
    @setFloatMode(.strict);
    var result: T = 0;
    for (src) |value| result += value;
    return result;
}

/// Adjacent pairs each round; an unpaired last element carries unchanged.
/// A recursive split at powers of two reproduces that tree with no scratch allocation.
pub fn sumTree(comptime T: type, src: []const T) T {
    requireFloat(T);
    @setFloatMode(.strict);
    if (src.len == 0) return 0;
    if (src.len == 1) return src[0];
    const split = treeSplit(src.len);
    return sumTree(T, src[0..split]) + sumTree(T, src[split..]);
}

fn treeSplit(len: usize) usize {
    var split: usize = 1;
    while (split <= (len - 1) / 2) split *= 2;
    return split;
}

fn requireIntSum(comptime T: type, comptime Acc: type) void {
    blocks.requireElement(T);
    if (@typeInfo(T) != .int or @typeInfo(Acc) != .int)
        @compileError("sumOrderedAs/sumTreeAs require integer inputs and accumulators");
}

fn add(comptime Acc: type, a: Acc, b: Acc, comptime overflow: Overflow) Acc {
    return switch (overflow) {
        .checked => a + b,
        .wrapping => a +% b,
        .saturating => a +| b,
    };
}

pub fn sumOrderedAs(comptime T: type, comptime Acc: type, src: []const T, comptime overflow: Overflow) Acc {
    requireIntSum(T, Acc);
    var result: Acc = 0;
    for (src) |value| result = add(Acc, result, @intCast(value), overflow);
    return result;
}

pub fn sumTreeAs(comptime T: type, comptime Acc: type, src: []const T, comptime overflow: Overflow) Acc {
    requireIntSum(T, Acc);
    if (src.len == 0) return 0;
    if (src.len == 1) return @intCast(src[0]);
    const split = treeSplit(src.len);
    return add(Acc, sumTreeAs(T, Acc, src[0..split], overflow), sumTreeAs(T, Acc, src[split..], overflow), overflow);
}

/// Finds both integer extrema in one traversal. An empty slice returns null.
pub fn minMaxInt(comptime T: type, src: []const T) ?IntExtrema(T) {
    blocks.requireElement(T);
    if (@typeInfo(T) != .int) @compileError("minMaxInt requires an integer element type");
    if (src.len == 0) {
        @branchHint(.unlikely);
        return null;
    }

    const D = blocks.Block(T, .native);
    if (D.N > 1 and src.len >= D.N) return vectorExtrema(D, src);

    const Short = blocks.Block(T, .{ .cap = 128 / @bitSizeOf(T) });
    if (Short.N > 1 and Short.N < D.N and src.len >= Short.N)
        return vectorExtrema(Short, src);

    var minimum = src[0];
    var maximum = minimum;
    for (src[1..]) |value| {
        minimum = @min(minimum, value);
        maximum = @max(maximum, value);
    }
    return .{ .minimum = minimum, .maximum = maximum };
}

fn IntExtrema(comptime T: type) type {
    return struct { minimum: T, maximum: T };
}

inline fn vectorExtrema(comptime D: type, src: []const D.T) IntExtrema(D.T) {
    var minimum = D.load(src);
    var maximum = minimum;
    var offset: usize = D.N;
    if (src.len >= 3 * D.N) {
        var other_minimum = D.load(src[D.N..]);
        var other_maximum = other_minimum;
        offset = 2 * D.N;
        while (src.len - offset >= 2 * D.N) : (offset += 2 * D.N) {
            const a = D.load(src[offset..]);
            const b = D.load(src[offset + D.N ..]);
            minimum = @min(minimum, a);
            maximum = @max(maximum, a);
            other_minimum = @min(other_minimum, b);
            other_maximum = @max(other_maximum, b);
        }
        minimum = @min(minimum, other_minimum);
        maximum = @max(maximum, other_maximum);
    }
    if (src.len - offset > D.N) {
        const next = D.load(src[offset..]);
        minimum = @min(minimum, next);
        maximum = @max(maximum, next);
        offset += D.N;
    }
    if (offset != src.len) {
        // The last full vector can overlap processed elements because extrema are idempotent.
        const last = D.load(src[src.len - D.N ..]);
        minimum = @min(minimum, last);
        maximum = @max(maximum, last);
    }
    return .{ .minimum = @reduce(.Min, minimum), .maximum = @reduce(.Max, maximum) };
}
