const std = @import("std");
const builtin = @import("builtin");
const compact = @import("compact_x86.zig");

const Half = @Vector(16, u8);
const Bytes = @Vector(32, u8);

pub fn supported(comptime T: type, comptime n: usize) bool {
    if ((T != u8 and T != i8) or builtin.cpu.arch != .x86_64 or builtin.zig_backend != .stage2_llvm) return false;
    return switch (n) {
        8, 16 => std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3),
        32 => std.Target.x86.featureSetHas(builtin.cpu.features, .avx2),
        else => false,
    };
}

fn controls(comptime n: usize) [n]@Vector(n, u8) {
    @setEvalBranchQuota(10_000);
    var table: [n]@Vector(n, u8) = undefined;
    for (&table, 0..) |*entry, position| {
        var row: [n]u8 = undefined;
        for (&row, 0..) |*index, lane| {
            if (lane == position) {
                index.* = if (n == 32) 0xff else n - 1;
            } else {
                const source = lane - @intFromBool(lane > position);
                index.* = @intCast(if (n == 32) (source + 1) % 16 else source);
            }
        }
        entry.* = row;
    }
    return table;
}

// Within each 128-bit half, take the carry byte and the first 15 input bytes.
inline fn shiftIn(carry: Bytes, input: Bytes) Bytes {
    return @shuffle(u8, carry, input, [32]i32{
        15, -1,  -2,  -3,  -4,  -5,  -6,  -7,  -8,  -9,  -10, -11, -12, -13, -14, -15,
        31, -17, -18, -19, -20, -21, -22, -23, -24, -25, -26, -27, -28, -29, -30, -31,
    });
}

pub inline fn insert(comptime T: type, comptime n: usize, value: @Vector(n, T), position: std.math.IntFittingRange(0, n - 1), inserted: T) @Vector(n, T) {
    const Table = struct {
        const rows = controls(n);
    };
    const byte: u8 = @bitCast(inserted);
    // The last input lane is dead. Keep the full register so LLVM does not
    // split a caller's unaligned block load into several small loads.
    var input: @Vector(n, u8) = if (n == 8) @bitCast(value) else asm (""
        : [out] "=x" (-> @Vector(n, u8)),
        : [in] "0" (@as(@Vector(n, u8), @bitCast(value))),
    );
    if (n <= 16) {
        input[n - 1] = byte;
        return @bitCast(compact.shuffleBytes(n, input, Table.rows[position]));
    }

    const low = std.simd.extract(input, 0, 16);
    if (position == 0)
        return @bitCast(shiftIn(std.simd.join(@as(Half, @splat(byte)), low), input));

    // Byte 15 starts both windows. Every source byte for an output lane
    // is now in its own half, including the carry into output lane 16.
    const windows = shiftIn(std.simd.join(low, low), input);
    const control = Table.rows[position];
    if (@extern(*const fn (u8) callconv(.c) bool, .{ .name = "llvm.is.constant.i8" })(byte) and byte <= 240) {
        // Valid indices are 0..15 and the hole is 255. Saturating subtraction
        // yields zero for every index and exactly the literal byte at the hole.
        const at_position = control -| @as(Bytes, @splat(~byte));
        return @bitCast(compact.shuffleBytes(32, windows, control) | at_position);
    }
    const fill: Bytes = @splat(byte);
    return @bitCast(compact.shuffleBytes(32, windows ^ fill, control) ^ fill);
}
