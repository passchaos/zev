const std = @import("std");
const blocks = @import("../block.zig");
const x86 = @import("saturating_x86.zig");
const signed_x86 = @import("saturating_signed_x86.zig");

/// Returns true iff `T` and `Acc` are standard unsigned SIMD integer types
/// with `@bitSizeOf(Acc) >= @bitSizeOf(T)`, so every `@intCast(value)` is
/// lossless and cannot trap, and unsigned saturating addition is strictly
/// associative and monotone: `min(sum, maxInt(Acc))`.
pub fn supported(comptime T: type, comptime Acc: type) bool {
    const ti = @typeInfo(T);
    const ai = @typeInfo(Acc);
    if (ti != .int or ai != .int) return false;
    if (ti.int.signedness != .unsigned or ai.int.signedness != .unsigned) return false;
    const tb = ti.int.bits;
    const ab = ai.int.bits;
    if (ab < tb) return false;
    if (tb != 8 and tb != 16 and tb != 32 and tb != 64) return false;
    return ab == 8 or ab == 16 or ab == 32 or ab == 64;
}

/// Returns true iff `T -> Acc` is a lossless signed-accumulator saturating pair
/// (`i8/u8/i16/u16/i32/u32/i64 -> i8/i16/i32/i64` with every `T` value fitting `Acc`).
pub fn supportedSigned(comptime T: type, comptime Acc: type) bool {
    return signed_x86.supported(T, Acc);
}

/// Runtime unsigned saturating reduction for all 10 valid unsigned (T, Acc) pairs.
pub inline fn sum(comptime T: type, comptime Acc: type, src: []const T) Acc {
    comptime std.debug.assert(supported(T, Acc));
    if (comptime x86.supported) return x86.sum(T, Acc, src);
    return sumPortable(T, Acc, src);
}

/// Runtime signed-accumulator ordered saturating reduction for all 16 valid (T, Acc) pairs.
pub inline fn sumSignedOrdered(comptime T: type, comptime Acc: type, src: []const T) Acc {
    comptime std.debug.assert(supportedSigned(T, Acc));
    return signed_x86.sumOrdered(T, Acc, src);
}

fn sumPortable(comptime T: type, comptime Acc: type, src: []const T) Acc {
    if (comptime T == Acc and (T == u8 or T == u16)) {
        const D = blocks.Block(T, .native);
        if (comptime D.N > 1) {
            if (src.len >= D.N) return sumPortableSameNarrow(T, src);
            if (D.N > 4 and src.len > 3) return shortPortableNarrow(T, src);
        }
    } else if (comptime @bitSizeOf(T) < @bitSizeOf(Acc) and (T == u8 or T == u16 or T == u32)) {
        const D = blocks.Block(T, .native);
        if (comptime D.N > 1) {
            if (src.len >= D.N) return sumPortableWiden(T, Acc, src);
        }
    }
    var result: Acc = 0;
    for (src) |value| result +|= value;
    return result;
}

fn shortPortableNarrow(comptime T: type, src: []const T) T {
    comptime std.debug.assert(T == u8 or T == u16);
    const D = blocks.Block(T, .native);
    comptime std.debug.assert(D.N * @bitSizeOf(T) <= 512);
    comptime std.debug.assert((D.N - 1) * @as(u64, std.math.maxInt(T)) <= std.math.maxInt(u32));
    var total: u32 = 0;
    var offset: usize = 0;
    comptime var lanes = D.N / 2;
    inline while (lanes > 0) : (lanes /= 2) {
        if (src.len - offset >= lanes) {
            const B = blocks.Block(T, .{ .fixed = lanes });
            const Wide = @Vector(lanes, u32);
            total += @reduce(.Add, @as(Wide, @intCast(B.load(src[offset..][0..lanes]))));
            offset += lanes;
        }
    }
    return @intCast(@min(total, std.math.maxInt(T)));
}

fn sumPortableSameNarrow(comptime T: type, src: []const T) T {
    const D = blocks.Block(T, .native);
    const ways = 4;
    var acc: [ways]D.V = @splat(@splat(0));
    var offset: usize = 0;
    while (src.len - offset >= ways * D.N) : (offset += ways * D.N) {
        inline for (0..ways) |i| acc[i] +|= D.load(src[offset + i * D.N ..]);
    }
    var combined = (acc[0] +| acc[1]) +| (acc[2] +| acc[3]);
    while (src.len - offset >= D.N) : (offset += D.N) combined +|= D.load(src[offset..]);
    comptime std.debug.assert((2 * D.N - 1) * @as(u64, std.math.maxInt(T)) <= std.math.maxInt(u32));
    const Wide = @Vector(D.N, u32);
    var total: u32 = @reduce(.Add, @as(Wide, @intCast(combined)));
    for (src[offset..]) |value| total += value;
    return @intCast(@min(total, std.math.maxInt(T)));
}

fn sumPortableWiden(comptime T: type, comptime Acc: type, src: []const T) Acc {
    const D64 = blocks.Block(u64, .native);
    if (comptime D64.N <= 1) {
        var result: Acc = 0;
        for (src) |value| result +|= value;
        return result;
    }
    const In = blocks.Block(T, .{ .fixed = D64.N });
    const ways = 4;
    // Bound each chunk so 4 * groups * D64.N * maxInt(T) < 2^63.
    const max_groups: usize = if (T == u32) (1 << 26) / D64.N else (1 << 30) / D64.N;
    var total: u64 = 0;
    var offset: usize = 0;
    while (src.len - offset >= ways * D64.N) {
        var acc: [ways]D64.V = @splat(@splat(0));
        const groups = @min((src.len - offset) / (ways * D64.N), max_groups);
        for (0..groups) |_| {
            inline for (0..ways) |i| acc[i] +%= @as(D64.V, @intCast(In.load(src[offset + i * D64.N ..])));
            offset += ways * D64.N;
        }
        const combined = (acc[0] +% acc[1]) +% (acc[2] +% acc[3]);
        total +|= @reduce(.Add, combined);
        if (total >= std.math.maxInt(Acc)) return std.math.maxInt(Acc);
    }
    if (src.len - offset >= D64.N) {
        var tail: D64.V = @splat(0);
        while (src.len - offset >= D64.N) : (offset += D64.N) {
            tail +%= @as(D64.V, @intCast(In.load(src[offset..])));
        }
        total +|= @reduce(.Add, tail);
    }
    for (src[offset..]) |value| total +|= value;
    return @intCast(@min(total, std.math.maxInt(Acc)));
}
