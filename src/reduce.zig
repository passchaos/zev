const std = @import("std");
const builtin = @import("builtin");
const blocks = @import("block.zig");

const llvm_sse41 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_1);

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
    const D = blocks.Block(T, .native);
    const Short = blocks.Block(T, .{ .cap = 128 / @bitSizeOf(T) });
    if (!@inComptime() and comptime (llvm_sse41 and @bitSizeOf(T) <= 16 and Short.N * @bitSizeOf(T) == 128)) {
        if (src.len < 4) {
            @branchHint(.unlikely);
            return tinyExtrema(T, src);
        }
        // A single 256-bit word block reduces faster as two 128-bit loads.
        const native_start = if (@bitSizeOf(T) == 16 and D.N == 2 * Short.N) D.N + 1 else D.N;
        if (src.len >= native_start) return vectorExtrema(D, src);
        if (src.len >= Short.N) {
            if (D.N > 2 * Short.N) return vectorExtrema(Short, src);
            // Two in-bounds loads cover the entire slice at this width.
            const first = Short.load(src);
            const last = Short.load(src[src.len - Short.N ..]);
            return .{ .minimum = @reduce(.Min, @min(first, last)), .maximum = @reduce(.Max, @max(first, last)) };
        }
        if (@bitSizeOf(T) == 8 and src.len >= 8)
            return edgeExtrema(blocks.Block(T, .{ .fixed = 8 }), src);
        return edgeExtrema(blocks.Block(T, .{ .fixed = 4 }), src);
    }
    if (src.len == 0) {
        @branchHint(.unlikely);
        return null;
    }

    if (D.N > 1 and src.len >= D.N) return vectorExtrema(D, src);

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

inline fn tinyExtrema(comptime T: type, src: []const T) ?IntExtrema(T) {
    if (src.len == 0) {
        @branchHint(.unlikely);
        return null;
    }
    const first = src[0];
    if (src.len == 1) return .{ .minimum = first, .maximum = first };
    const second = src[1];
    const minimum = @min(first, second);
    const maximum = @max(first, second);
    if (src.len == 2) return .{ .minimum = minimum, .maximum = maximum };
    const third = src[2];
    return .{ .minimum = @min(minimum, third), .maximum = @max(maximum, third) };
}

inline fn edgeExtrema(comptime D: type, src: []const D.T) IntExtrema(D.T) {
    const first = D.load(src);
    const last = D.load(src[src.len - D.N ..]);
    const values = std.simd.join(first, last);
    if (@bitSizeOf(D.T) == 8) {
        // Eight 16-bit lanes use the SSE4.1 horizontal minimum instruction.
        const Word = @Int(@typeInfo(D.T).int.signedness, 16);
        const Wide = @Vector(8, Word);
        const minimum: Wide = if (D.N == 4) values else @min(first, last);
        const maximum: Wide = if (D.N == 4) values else @max(first, last);
        return .{ .minimum = @intCast(@reduce(.Min, minimum)), .maximum = @intCast(@reduce(.Max, maximum)) };
    }
    return .{ .minimum = @reduce(.Min, values), .maximum = @reduce(.Max, values) };
}

inline fn vectorExtrema(comptime D: type, src: []const D.T) IntExtrema(D.T) {
    var minimum = D.load(src);
    var maximum = minimum;
    var offset: usize = D.N;
    // Short narrow-integer ranges can go directly to the overlapping final load.
    if (!llvm_sse41 or @bitSizeOf(D.T) > 16 or src.len > 2 * D.N) {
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
    }
    if (offset != src.len) {
        // The last full vector can overlap processed elements because extrema are idempotent.
        const last = D.load(src[src.len - D.N ..]);
        minimum = @min(minimum, last);
        maximum = @max(maximum, last);
    }
    return .{ .minimum = @reduce(.Min, minimum), .maximum = @reduce(.Max, maximum) };
}
