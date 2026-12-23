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

fn ControlTable(comptime n: usize) type {
    return struct {
        // For short stores the last row is the identity and means append.
        const rows = blk: {
            @setEvalBranchQuota(10_000);
            var table: [if (n == 32) n else n + 1]@Vector(n, u8) = undefined;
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
            break :blk table;
        };
    };
}

// Within each 128-bit half, take the carry byte and the first 15 input bytes.
inline fn shiftIn(carry: Bytes, input: Bytes) Bytes {
    return @shuffle(u8, carry, input, [32]i32{
        15, -1,  -2,  -3,  -4,  -5,  -6,  -7,  -8,  -9,  -10, -11, -12, -13, -14, -15,
        31, -17, -18, -19, -20, -21, -22, -23, -24, -25, -26, -27, -28, -29, -30, -31,
    });
}

pub inline fn insert(comptime T: type, comptime n: usize, value: @Vector(n, T), position: std.math.IntFittingRange(0, n - 1), inserted: T) @Vector(n, T) {
    const byte: u8 = @bitCast(inserted);
    // The last input lane is dead. Keep the full register so LLVM does not
    // split a caller's unaligned block load into several small loads.
    var input: @Vector(n, u8) = if (n == 8) @bitCast(value) else asm (""
        : [out] "=x" (-> @Vector(n, u8)),
        : [in] "0" (@as(@Vector(n, u8), @bitCast(value))),
    );
    if (n <= 16) {
        input[n - 1] = byte;
        return @bitCast(compact.shuffleBytes(n, input, ControlTable(n).rows[position]));
    }

    const low = std.simd.extract(input, 0, 16);
    if (position == 0)
        return @bitCast(shiftIn(std.simd.join(@as(Half, @splat(byte)), low), input));

    // Byte 15 starts both windows. Every source byte for an output lane
    // is now in its own half, including the carry into output lane 16.
    const windows = shiftIn(std.simd.join(low, low), input);
    const control = ControlTable(n).rows[position];
    if (@extern(*const fn (u8) callconv(.c) bool, .{ .name = "llvm.is.constant.i8" })(byte) and byte <= 240) {
        // Valid indices are 0..15 and the hole is 255. Saturating subtraction
        // yields zero for every index and exactly the literal byte at the hole.
        const at_position = control -| @as(Bytes, @splat(~byte));
        return @bitCast(compact.shuffleBytes(32, windows, control) | at_position);
    }
    const fill: Bytes = @splat(byte);
    return @bitCast(compact.shuffleBytes(32, windows ^ fill, control) ^ fill);
}

// The second store starts at output 1 for a hole in the low half, or at
// output 0 for a hole in the high half. That makes every copied byte local
// to its 128-bit half. The scalar store supplies the hole afterwards.
const store_controls: [32]Bytes = blk: {
    @setEvalBranchQuota(10_000);
    var table: [32]Bytes = undefined;
    for (&table, 0..) |*entry, position| {
        const offset = @intFromBool(position < 16);
        var row: [32]u8 = undefined;
        for (&row, 0..) |*index, lane| {
            const output = lane + offset;
            index.* = if (output == position) 0xff else @intCast((output - @intFromBool(output > position)) % 16);
        }
        entry.* = row;
    }
    break :blk table;
};

pub inline fn store(comptime n: usize, out: *[n + 1]u8, input: @Vector(n, u8), position: usize, byte: u8) void {
    if (n <= 16) {
        // If the caller selects either end, the whole block stays contiguous.
        // Query the proof at compile time so arbitrary positions pay no branch.
        const endpoint = (position & (n - 1)) == 0;
        if (@extern(*const fn (bool) callconv(.c) bool, .{ .name = "llvm.is.constant.i1" })(endpoint) and endpoint) {
            const start: usize = @intFromBool(position == 0);
            out[start..][0..n].* = input;
            out[position] = byte;
            return;
        }
        out[1..][0..n].* = input;
        out[0..n].* = compact.shuffleBytes(n, input, ControlTable(n).rows[position]);
        out[position] = byte;
        return;
    }
    if (position == n) {
        out[0..n].* = input;
        out[n] = byte;
        return;
    }
    const literal = @extern(*const fn (u8) callconv(.c) bool, .{ .name = "llvm.is.constant.i8" })(byte);
    if (literal and position == 0) {
        out[0] = byte;
        out[1..33].* = input;
        return;
    }
    if (literal and byte != 0) {
        // The shifted copy already contains the complete suffix. A literal
        // can be put in the spare byte of the affected half before shuffling.
        out[1..33].* = input;
        const lo = std.simd.extract(input, 0, 16);
        if (position < 16) {
            out[0..16].* = insert(u8, 16, lo, @intCast(position), byte);
        } else {
            out[0..16].* = lo;
            const hi = std.simd.extract(input, 16, 16);
            out[16..32].* = insert(u8, 16, hi, @intCast(position - 16), byte);
        }
        return;
    }
    const offset: usize = @intFromBool(position < 16);
    out[1 - offset ..][0..32].* = input;
    out[offset..][0..32].* = compact.shuffleBytes(32, input, store_controls[position]);
    // The shuffle itself supplies a literal zero at every interior hole.
    if (!literal) out[position] = byte;
}
