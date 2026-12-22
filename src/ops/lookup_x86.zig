const std = @import("std");

const Bytes32 = @Vector(32, u8);
const Words16 = @Vector(16, u16);

inline fn broadcast16(comptime offset: usize, table: anytype) Bytes32 {
    const mask: @Vector(32, i32) = comptime blk: {
        var lanes: [32]i32 = undefined;
        for (&lanes, 0..) |*lane, i| lane.* = @intCast(offset + i % 16);
        break :blk lanes;
    };
    return @shuffle(u8, table, undefined, mask);
}

inline fn selectHalf(low: Bytes32, high: Bytes32, indices: Bytes32, comptime bit: u4) Bytes32 {
    // VPBLENDVB takes the sign bit of each byte. A word shift still
    // puts the selected bit in that position independently in each byte.
    const words: Words16 = @bitCast(indices);
    const mask: Bytes32 = @bitCast(words << @splat(7 - bit));
    return @extern(*const fn (Bytes32, Bytes32, Bytes32) callconv(.c) Bytes32, .{
        .name = "llvm.x86.avx2.pblendvb",
    })(low, high, mask);
}

inline fn shuffle32(comptime table_len: usize, table: @Vector(table_len, u8), indices: Bytes32) Bytes32 {
    const shuffle = @extern(*const fn (Bytes32, Bytes32) callconv(.c) Bytes32, .{
        .name = "llvm.x86.avx2.pshuf.b",
    });
    // VPSHUFB zeros a lane when its index has bit 7 set. The saturating
    // bias sets that bit exactly for invalid indices and keeps the low
    // four lookup bits unchanged for valid ones.
    const shuffle_indices = indices +| @as(Bytes32, @splat(128 - table_len));
    var candidates: [table_len / 16]Bytes32 = undefined;
    inline for (&candidates, 0..) |*block, i| {
        block.* = shuffle(broadcast16(i * 16, table), shuffle_indices);
    }
    const levels = comptime std.math.log2_int(usize, table_len / 16);
    inline for (0..levels) |level| {
        inline for (0..candidates.len >> (level + 1)) |i| {
            candidates[i] = selectHalf(candidates[i * 2], candidates[i * 2 + 1], indices, 4 + level);
        }
    }
    return candidates[0];
}

pub inline fn avx2(comptime n: usize, comptime table_len: usize, table: @Vector(table_len, u8), indices: @Vector(n, u8)) @Vector(n, u8) {
    if (n == 32) return shuffle32(table_len, table, indices);
    var halves: [2]Bytes32 = undefined;
    inline for (&halves, 0..) |*result, half| {
        const mask: @Vector(32, i32) = comptime blk: {
            var lanes: [32]i32 = undefined;
            for (&lanes, 0..) |*lane, i| lane.* = @intCast(half * 32 + i);
            break :blk lanes;
        };
        result.* = shuffle32(table_len, table, @shuffle(u8, indices, undefined, mask));
    }
    return @bitCast(halves);
}

pub inline fn vbmi(comptime n: usize, table: @Vector(n, u8), indices: @Vector(n, u8)) @Vector(n, u8) {
    const V = @Vector(n, u8);
    const permute = @extern(*const fn (V, V) callconv(.c) V, .{
        .name = std.fmt.comptimePrint("llvm.x86.avx512.permvar.qi.{d}", .{n * 8}),
    });
    return @select(u8, indices < @as(V, @splat(n)), permute(table, indices), @as(V, @splat(0)));
}

pub inline fn vbmi2Tables(comptime n: usize, a: @Vector(n, u8), b: @Vector(n, u8), indices: @Vector(n, u8)) @Vector(n, u8) {
    const V = @Vector(n, u8);
    const permute = @extern(*const fn (V, V, V) callconv(.c) V, .{
        .name = std.fmt.comptimePrint("llvm.x86.avx512.vpermi2var.qi.{d}", .{n * 8}),
    });
    return @select(u8, indices < @as(V, @splat(2 * n)), permute(a, indices, b), @as(V, @splat(0)));
}
