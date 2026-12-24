const std = @import("std");
const wide = @import("compact_wide_x86.zig");
const permuteDwords = @import("../intrinsics/x86_avx2.zig").permuteDwords;
const Dwords = @Vector(8, i32);

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    return lanes == 4 and (T == u64 or T == i64 or T == f64) and wide.supported(T);
}

// Full-width loads avoid byte-to-dword expansion. The sign bits encode the
// exact prefix, independently of the low three bits consumed by VPERMD.
const controls: [16]Dwords align(32) = blk: {
    var table: [16]Dwords = @splat(@splat(0));
    for (&table, 0..) |*row, bits| {
        var rank: usize = 0;
        for (0..4) |lane| {
            if (bits & (@as(usize, 1) << @intCast(lane)) != 0) {
                row[2 * rank] = @bitCast(@as(u32, @intCast(2 * lane)) | 0x8000_0000);
                row[2 * rank + 1] = @bitCast(@as(u32, @intCast(2 * lane + 1)) | 0x8000_0000);
                rank += 1;
            }
        }
    }
    break :blk table;
};

pub inline fn compress(comptime T: type, value: @Vector(4, T), bits: u4) @Vector(4, T) {
    return compressImpl(T, value, bits);
}
pub inline fn compressBits(comptime T: type, value: @Vector(4, T), bits: u32) @Vector(4, T) {
    std.debug.assert(bits < 16);
    return compressImpl(T, value, bits);
}
inline fn compressImpl(comptime T: type, value: @Vector(4, T), bits: anytype) @Vector(4, T) {
    if (comptime !supported(T, 4)) @compileError("qword compaction requires four u64/i64/f64 lanes and LLVM AVX2 + POPCNT");
    const control = asm (""
        : [result] "=x" (-> Dwords),
        : [value] "0" (controls[bits]),
    );
    return @bitCast(permuteDwords(@bitCast(value), control) & (control >> @as(Dwords, @splat(31))));
}

// A candidate, deliberately not the default public backend. Empty, singleton,
// and full masks avoid the LUT, permutation and masked-store completion path.
// All writes have element alignment; neither padding nor a readable suffix is
// required. In particular, an empty mask never dereferences dst.ptr.
pub inline fn store(comptime T: type, dst: []T, value: @Vector(4, T), bits: u4) usize {
    return storeImpl(T, dst, value, bits);
}
pub inline fn storeBits(comptime T: type, dst: []T, value: @Vector(4, T), bits: u32) usize {
    std.debug.assert(bits < 16);
    return storeImpl(T, dst, value, bits);
}
inline fn storeImpl(comptime T: type, dst: []T, value: @Vector(4, T), bits: anytype) usize {
    if (comptime !supported(T, 4)) @compileError("qword compaction requires four u64/i64/f64 lanes and LLVM AVX2 + POPCNT");
    const count: usize = @popCount(bits);
    std.debug.assert(dst.len >= count);
    switch (bits) {
        0 => return 0,
        1 => dst.ptr[0] = value[0],
        2 => dst.ptr[0] = value[1],
        4 => dst.ptr[0] = value[2],
        8 => dst.ptr[0] = value[3],
        15 => @as(*align(@alignOf(T)) @Vector(4, T), @ptrCast(dst.ptr)).* = value,
        else => {
            const packed_values: @Vector(4, T) = @bitCast(permuteDwords(@bitCast(value), controls[bits]));
            const low = @shuffle(T, packed_values, undefined, @Vector(2, i32){ 0, 1 });
            @as(*align(@alignOf(T)) @Vector(2, T), @ptrCast(dst.ptr)).* = low;
            if (count == 3) dst.ptr[2] = packed_values[2];
        },
    }
    return count;
}
