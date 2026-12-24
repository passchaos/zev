const std = @import("std");
const wide = @import("compact_wide_x86.zig");
const permuteDwords = @import("../intrinsics/x86_avx2.zig").permuteDwords;
const Dwords = @Vector(8, i32);

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    return lanes == 4 and (T == u64 or T == i64 or T == f64) and wide.supported(T);
}

// Full-width loads avoid byte-to-dword expansion. The sign bits encode the
// exact prefix, independently of the low three bits consumed by VPERMD.
const controls: [16]Dwords align(64) = blk: {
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
    const control = controls[bits];
    return @bitCast(permuteDwords(@bitCast(value), control) & (control >> @as(Dwords, @splat(31))));
}

// Store-only permutation controls: for count == 3, lanes 2..3 hold the final
// two selected elements [b, c] so the overlapping 16-byte tail write at dst+1
// completes the exact 3-element prefix with a single vextracti128 store.
const store_controls: [16]Dwords align(64) = blk: {
    var table: [16]Dwords = @splat(@splat(0));
    for (&table, 0..) |*row, bits| {
        var lanes_sel: [4]u32 = .{ 0, 0, 0, 0 };
        var count: usize = 0;
        for (0..4) |lane| {
            if (bits & (@as(usize, 1) << @intCast(lane)) != 0) {
                lanes_sel[count] = @intCast(lane);
                count += 1;
            }
        }
        const slots: [4]u32 = switch (count) {
            0 => .{ 0, 0, 0, 0 },
            1 => .{ lanes_sel[0], lanes_sel[0], lanes_sel[0], lanes_sel[0] },
            2 => .{ lanes_sel[0], lanes_sel[1], lanes_sel[0], lanes_sel[1] },
            3 => .{ lanes_sel[0], lanes_sel[1], lanes_sel[1], lanes_sel[2] },
            4 => .{ lanes_sel[0], lanes_sel[1], lanes_sel[2], lanes_sel[3] },
            else => unreachable,
        };
        for (slots, 0..) |src, dst_lane| {
            row[2 * dst_lane] = @intCast(2 * src);
            row[2 * dst_lane + 1] = @intCast(2 * src + 1);
        }
    }
    break :blk table;
};

// A candidate, deliberately not the default public backend. All writes have
// element alignment and touch strictly dst[0..count]; neither padding nor a
// readable suffix is required, and an empty mask never dereferences dst.ptr.
// Permute-first + count-based dispatch eliminates the 16-way jump table on
// mixed masks while avoiding vpmaskmovq's E-core and single-block penalties.
pub inline fn store(comptime T: type, dst: []T, value: @Vector(4, T), bits: u4) usize {
    return storeImpl(T, dst, value, bits);
}
pub inline fn storeBits(comptime T: type, dst: []T, value: @Vector(4, T), bits: u32) usize {
    std.debug.assert(bits < 16);
    return storeImpl(T, dst, value, bits);
}
inline fn storeImpl(comptime T: type, dst: []T, value: @Vector(4, T), bits: anytype) usize {
    if (comptime !supported(T, 4)) @compileError("qword compaction requires four u64/i64/f64 lanes and LLVM AVX2 + POPCNT");
    if (bits == 0) {
        @branchHint(.unlikely);
        return 0;
    }
    const count: usize = @popCount(bits);
    std.debug.assert(dst.len >= count);
    // Two-way count split ({3,4} via 16B+16B overlap at count-2; {1,2} via
    // 8B+8B at count-1 using f64 bit-views so LLVM emits zero-Port-5
    // vmovlps/vmovhps instead of vpextrq). All writes are pure bitwise copies
    // strictly within dst[0..count].
    const packed_values: @Vector(4, f64) = @bitCast(permuteDwords(@bitCast(value), store_controls[bits]));
    if (count >= 3) {
        const low = @shuffle(f64, packed_values, undefined, @Vector(2, i32){ 0, 1 });
        const high = @shuffle(f64, packed_values, undefined, @Vector(2, i32){ 2, 3 });
        @as(*align(@alignOf(T)) @Vector(2, f64), @ptrCast(dst.ptr)).* = low;
        @as(*align(@alignOf(T)) @Vector(2, f64), @ptrCast(dst.ptr + (count - 2))).* = high;
    } else {
        @as(*align(@alignOf(T)) f64, @ptrCast(dst.ptr)).* = packed_values[0];
        @as(*align(@alignOf(T)) f64, @ptrCast(dst.ptr + (count - 1))).* = packed_values[1];
    }
    return count;
}
