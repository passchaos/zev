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
    if (!@inComptime()) {
        const float_tree = @import("reduce/float_tree.zig");
        if (src.len > 8) return @call(.never_inline, float_tree.sum, .{ T, src });
        if (src.len == 8) return float_tree.reduce8(T, src);
    }
    if (src.len == 0) return 0;
    if (src.len == 1) return src[0];
    return floatTree(T, src);
}

// The public boundary keeps tiny calls out of recursive stack frames. Within
// the tree, combine pairs directly instead of calling two single-item leaves.
fn floatTree(comptime T: type, src: []const T) T {
    @setFloatMode(.strict);
    if (src.len == 1) return src[0];
    if (src.len == 2) return src[0] + src[1];
    if (src.len == 3) return (src[0] + src[1]) + src[2];
    // Spell out the same pairwise tree: no reassociation or zero padding.
    // Scalar expressions also let each backend choose its own vector lowering.
    if (src.len == 4) return (src[0] + src[1]) + (src[2] + src[3]);
    if (src.len == 8) {
        const left = (src[0] + src[1]) + (src[2] + src[3]);
        const right = (src[4] + src[5]) + (src[6] + src[7]);
        return left + right;
    }
    const split = treeSplit(src.len);
    return floatTree(T, src[0..split]) + floatTree(T, src[split..]);
}

fn treeSplit(len: usize) usize {
    // Called only for len >= 3; both resulting subtrees are nonempty.
    return std.math.floorPowerOfTwo(usize, len - 1);
}

test "tree sums split preserves every usize power boundary" {
    for (2..@bitSizeOf(usize)) |bit| {
        const power = @as(usize, 1) << @intCast(bit);
        try std.testing.expectEqual(power / 2, treeSplit(power - 1));
        try std.testing.expectEqual(power / 2, treeSplit(power));
        try std.testing.expectEqual(power, treeSplit(power + 1));
    }
    const highest = @as(usize, 1) << (@bitSizeOf(usize) - 1);
    try std.testing.expectEqual(highest, treeSplit(std.math.maxInt(usize)));
    try std.testing.expectEqual(highest, comptime treeSplit(std.math.maxInt(usize)));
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
    if (!@inComptime() and overflow == .saturating and T == Acc and (T == u8 or T == u16)) {
        const D = blocks.Block(T, .native);
        if (D.N > 1 and src.len >= D.N) return @import("reduce/saturating.zig").sum(T, src);
    }
    if (!@inComptime() and overflow == .wrapping and T == Acc) {
        const D = blocks.Block(T, .native);
        if (D.N > 1 and src.len >= D.N) return @import("reduce/wrapping.zig").sum(T, src);
    }
    if (!@inComptime() and overflow == .wrapping) {
        const widen = @import("reduce/wrapping_widen.zig");
        if (comptime widen.supported(T, Acc)) {
            const bytes_x86 = @import("reduce/wrapping_bytes_x86.zig");
            if (comptime (T == u8 or T == i8) and bytes_x86.supported) {
                const U = @Int(.unsigned, @bitSizeOf(Acc));
                if (comptime bytes_x86.has_long_avx2) {
                    if (src.len >= 512) return @bitCast(@as(U, @truncate(@call(.never_inline, bytes_x86.sumU64Long, .{ T, src }))));
                }
                if (src.len >= bytes_x86.short_min) return @bitCast(@as(U, @truncate(@call(.never_inline, bytes_x86.sumU64Short, .{ T, src }))));
            } else {
                const D = blocks.Block(T, .native);
                const min_len: usize = if (comptime @bitSizeOf(T) == 32)
                    @max(4, blocks.Block(u64, .native).N * (if (T == u32) @as(usize, 2) else 1))
                else if (comptime @bitSizeOf(T) == 16)
                    @min(D.N, 8)
                else
                    D.N;
                if (D.N > 1 and src.len >= min_len) return @call(.never_inline, widen.sum, .{ T, Acc, src });
            }
        }
    }
    var result: Acc = 0;
    for (src) |value| result = add(Acc, result, @intCast(value), overflow);
    return result;
}

pub fn sumTreeAs(comptime T: type, comptime Acc: type, src: []const T, comptime overflow: Overflow) Acc {
    requireIntSum(T, Acc);
    // Modular addition is associative; the tree and linear fold have identical
    // bits. Checked and signed saturation must retain the specified tree.
    if (overflow == .wrapping) return sumOrderedAs(T, Acc, src, .wrapping);
    // Dispatch native same-type saturation before tiny checks so long slices
    // reach the ordered boundary through a single length comparison.
    if (!@inComptime() and overflow == .saturating and T == Acc and (T == u8 or T == u16)) {
        const D = blocks.Block(T, .native);
        if (D.N > 4) {
            if (src.len >= D.N) return @call(.never_inline, sumOrderedAs, .{ T, Acc, src, .saturating });
            if (src.len > 3) return @call(.always_inline, @import("reduce/saturating.zig").short, .{ T, src });
        }
    }
    if (src.len == 0) return 0;
    if (src.len == 1) return @intCast(src[0]);
    // Unsigned saturation is min(sum, maxInt(Acc)), also associative. Still
    // convert EVERY input: reaching max does not make later invalid casts legal.
    // Keep 2/3-item trees and the loop's frame separate from the tiny boundary.
    if (overflow == .saturating and @typeInfo(Acc).int.signedness == .unsigned and src.len > 3) {
        if (@inComptime()) return sumOrderedAs(T, Acc, src, .saturating);
        return @call(.never_inline, sumOrderedAs, .{ T, Acc, src, .saturating });
    }
    // Keep tiny nonassociative calls out of the larger fixed-leaf tree frame.
    // Unsigned saturation retains its independently calibrated front gate.
    if (overflow == .checked or @typeInfo(Acc).int.signedness == .signed) {
        if (src.len == 2) return add(Acc, @intCast(src[0]), @intCast(src[1]), overflow);
        if (src.len == 3) return add(Acc, add(Acc, @intCast(src[0]), @intCast(src[1]), overflow), @intCast(src[2]), overflow);
    }
    return intTree(T, Acc, src, overflow);
}

fn intTree(comptime T: type, comptime Acc: type, src: []const T, comptime overflow: Overflow) Acc {
    if (src.len == 1) return @intCast(src[0]);
    if (src.len == 2) return add(Acc, @intCast(src[0]), @intCast(src[1]), overflow);
    if (src.len == 3) return add(Acc, add(Acc, @intCast(src[0]), @intCast(src[1]), overflow), @intCast(src[2]), overflow);
    // Fixed leaves retain every conversion and the exact adjacent-pair tree.
    // In particular, signed saturation and checked addition cannot be folded
    // linearly even when the final result would fit.
    if (src.len == 4) {
        const left = add(Acc, @intCast(src[0]), @intCast(src[1]), overflow);
        const right = add(Acc, @intCast(src[2]), @intCast(src[3]), overflow);
        return add(Acc, left, right, overflow);
    }
    if (src.len == 8) {
        const a = add(Acc, @intCast(src[0]), @intCast(src[1]), overflow);
        const b = add(Acc, @intCast(src[2]), @intCast(src[3]), overflow);
        const left = add(Acc, a, b, overflow);
        const c = add(Acc, @intCast(src[4]), @intCast(src[5]), overflow);
        const d = add(Acc, @intCast(src[6]), @intCast(src[7]), overflow);
        const right = add(Acc, c, d, overflow);
        return add(Acc, left, right, overflow);
    }
    const split = treeSplit(src.len);
    return add(Acc, intTree(T, Acc, src[0..split], overflow), intTree(T, Acc, src[split..], overflow), overflow);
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
