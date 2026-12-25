const std = @import("std");
const builtin = @import("builtin");
const avx2_ops = @import("../intrinsics/x86_avx2.zig");

const has_sse41 = builtin.cpu.arch == .x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_1);

const Bytes16 = @Vector(16, u8);
const Words8 = @Vector(8, u16);
const Bytes32 = @Vector(32, u8);

inline fn selectHalf16(low: Bytes16, high: Bytes16, indices: Bytes16, comptime bit: u4) Bytes16 {
    const words: Words8 = @bitCast(indices);
    const mask: Bytes16 = @bitCast(words << @splat(7 - bit));
    return @extern(*const fn (Bytes16, Bytes16, Bytes16) callconv(.c) Bytes16, .{
        .name = "llvm.x86.sse41.pblendvb",
    })(low, high, mask);
}

inline fn shuffle16Xor(comptime table_len: usize, table_chunks: [table_len / 16]Bytes16, indices: Bytes16) Bytes16 {
    const bias: Bytes16 = @splat(0x70);
    var acc = avx2_ops.shuffleBytes128(table_chunks[0], indices +| bias);
    inline for (1..table_len / 16) |k| {
        const shifted = (indices ^ @as(Bytes16, @splat(@intCast(k * 16)))) +| bias;
        acc |= avx2_ops.shuffleBytes128(table_chunks[k], shifted);
    }
    return acc;
}

inline fn shuffle16Blend(comptime table_len: usize, table_chunks: [table_len / 16]Bytes16, indices: Bytes16) Bytes16 {
    const shuffle_indices = if (comptime table_len == 128)
        indices
    else
        indices +| @as(Bytes16, @splat(128 - table_len));
    var candidates: [table_len / 16]Bytes16 = undefined;
    inline for (&candidates, 0..) |*block, i| {
        block.* = avx2_ops.shuffleBytes128(table_chunks[i], shuffle_indices);
    }
    const levels = comptime std.math.log2_int(usize, table_len / 16);
    inline for (0..levels) |level| {
        inline for (0..candidates.len >> (level + 1)) |i| {
            candidates[i] = selectHalf16(candidates[i * 2], candidates[i * 2 + 1], indices, 4 + level);
        }
    }
    return candidates[0];
}

pub inline fn ssse3(comptime n: usize, comptime table_len: usize, table: @Vector(table_len, u8), indices: @Vector(n, u8)) @Vector(n, u8) {
    if (comptime n == 8) {
        // For table_len == 8, zero-extending the 8-byte table into the upper
        // 8 bytes of a 16-byte register makes lanes 8..15 zero automatically,
        // so both 8-byte and 16-byte tables share the 0x70 saturating bias.
        const table16: Bytes16 = if (table_len == 8)
            @bitCast(@Vector(2, u64){ @bitCast(table), 0 })
        else
            table;
        const idx16: Bytes16 = @bitCast(@Vector(2, u64){ @bitCast(indices), 0 });
        const res16: @Vector(2, u64) = @bitCast(avx2_ops.shuffleBytes128(table16, idx16 +| @as(Bytes16, @splat(0x70))));
        return @bitCast(res16[0]);
    }
    const table_chunks: [table_len / 16]Bytes16 = @bitCast(table);
    if (comptime n == 16) {
        if (comptime table_len == 16)
            return avx2_ops.shuffleBytes128(table_chunks[0], indices +| @as(Bytes16, @splat(0x70)));
        return shuffle16Xor(table_len, table_chunks, indices);
    }
    const idx_chunks: [n / 16]Bytes16 = @bitCast(indices);
    var out: [n / 16]Bytes16 = undefined;
    inline for (0..n / 16) |i| {
        out[i] = if (comptime has_sse41)
            shuffle16Blend(table_len, table_chunks, idx_chunks[i])
        else
            shuffle16Xor(table_len, table_chunks, idx_chunks[i]);
    }
    return @bitCast(out);
}

inline fn broadcast16(comptime offset: usize, table: anytype) Bytes32 {
    const mask: @Vector(32, i32) = comptime blk: {
        var lanes: [32]i32 = undefined;
        for (&lanes, 0..) |*lane, i| lane.* = @intCast(offset + i % 16);
        break :blk lanes;
    };
    return @shuffle(u8, table, undefined, mask);
}

inline fn shuffle32(comptime table_len: usize, table_chunks: [table_len / 16]Bytes32, indices: Bytes32) Bytes32 {
    // For any byte index, (idx ^ (k * 16)) < 16 iff idx is in [16*k, 16*k + 15].
    // Adding 0x70 with unsigned saturation sets bit 7 (zeroed by VPSHUFB) for
    // all indices outside chunk k while preserving the low 4 bits inside chunk k,
    // allowing chunks to be combined with 1-uop VPOR instead of multi-uop VPBLENDVB.
    const bias: Bytes32 = @splat(0x70);
    var acc = avx2_ops.shuffleBytes(table_chunks[0], indices +| bias);
    inline for (1..table_len / 16) |k| {
        const shifted = (indices ^ @as(Bytes32, @splat(@intCast(k * 16)))) +| bias;
        acc |= avx2_ops.shuffleBytes(table_chunks[k], shifted);
    }
    return acc;
}

pub inline fn avx2(comptime n: usize, comptime table_len: usize, table: @Vector(table_len, u8), indices: @Vector(n, u8)) @Vector(n, u8) {
    var table_chunks: [table_len / 16]Bytes32 = undefined;
    inline for (&table_chunks, 0..) |*chunk, i| {
        chunk.* = broadcast16(i * 16, table);
    }
    if (n == 32) return shuffle32(table_len, table_chunks, indices);
    const halves: [2]Bytes32 = @bitCast(indices);
    return @bitCast([2]Bytes32{
        shuffle32(table_len, table_chunks, halves[0]),
        shuffle32(table_len, table_chunks, halves[1]),
    });
}

pub inline fn vbmi(comptime n: usize, table: @Vector(n, u8), indices: @Vector(n, u8)) @Vector(n, u8) {
    const V = @Vector(n, u8);
    const shuffled = @extern(*const fn (V, V) callconv(.c) V, .{
        .name = std.fmt.comptimePrint("llvm.x86.avx512.permvar.qi.{d}", .{n * 8}),
    })(table, indices);
    return @select(u8, indices < @as(V, @splat(n)), shuffled, @as(V, @splat(0)));
}

pub inline fn vbmi2Tables(comptime n: usize, a: @Vector(n, u8), b: @Vector(n, u8), indices: @Vector(n, u8)) @Vector(n, u8) {
    const V = @Vector(n, u8);
    const shuffled = @extern(*const fn (V, V, V) callconv(.c) V, .{
        .name = std.fmt.comptimePrint("llvm.x86.avx512.vpermi2var.qi.{d}", .{n * 8}),
    })(a, indices, b);
    return @select(u8, indices < @as(V, @splat(2 * n)), shuffled, @as(V, @splat(0)));
}
