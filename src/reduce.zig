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
