const std = @import("std");
const z = @import("root.zig");

test "interleave and deinterleave are inverse at every supported logical width" {
    inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |n| {
        const D = z.Block(u16, .{ .fixed = n });
        var a: [n]u16 = undefined;
        var b: [n]u16 = undefined;
        for (&a, &b, 0..) |*ap, *bp, i| {
            ap.* = @intCast(i);
            bp.* = @intCast(i + n);
        }
        const low = D.interleaveLow(a, b);
        const high = D.interleaveHigh(a, b);
        const aa: [n]u16 = D.deinterleaveEven(low, high);
        const bb: [n]u16 = D.deinterleaveOdd(low, high);
        try std.testing.expectEqualSlices(u16, &a, &aa);
        try std.testing.expectEqualSlices(u16, &b, &bb);
    }
}

test "compress expand preserve order signed zeros and NaN payload bits" {
    const D = z.Block(f32, .{ .fixed = 4 });
    const input: D.V = .{ -0.0, 10, @bitCast(@as(u32, 0x7fc12345)), 20 };
    const mask = D.Mask.fromBits(0b0101);
    const compacted = D.compress(mask, input);
    const packed_bits: [4]u32 = @bitCast(compacted);
    const restored_bits: [4]u32 = @bitCast(D.expand(mask, compacted, 0));
    try std.testing.expectEqualSlices(u32, &.{ 0x80000000, 0x7fc12345, 0, 0 }, &packed_bits);
    try std.testing.expectEqualSlices(u32, &.{ 0x80000000, 0, 0x7fc12345, 0 }, &restored_bits);
}

test "integer builtins and rotations match scalar bit semantics for every type" {
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64 }) |T| {
        const D = z.Block(T, .{ .fixed = 4 });
        const U = @Int(.unsigned, @bitSizeOf(T));
        const Shift = std.math.Log2Int(T);
        const bits: [4]U = .{ 0, 1, std.math.maxInt(U), 0x55 };
        const value: D.V = @bitCast(@as(@Vector(4, U), bits));
        const counts: [4]T = D.popCount(value);
        const leading: [4]T = D.clz(value);
        const trailing: [4]T = D.ctz(value);
        const bytes: [4]T = D.byteSwap(value);
        const reversed: [4]T = D.bitReverse(value);
        for (bits, 0..) |b, i| {
            try std.testing.expectEqual(@as(T, @intCast(@popCount(b))), counts[i]);
            try std.testing.expectEqual(@as(T, @intCast(@clz(b))), leading[i]);
            try std.testing.expectEqual(@as(T, @intCast(@ctz(b))), trailing[i]);
            try std.testing.expectEqual(@as(U, @byteSwap(b)), @as(U, @bitCast(bytes[i])));
            try std.testing.expectEqual(@as(U, @bitReverse(b)), @as(U, @bitCast(reversed[i])));
        }
        for (0..@bitSizeOf(T)) |count| {
            const rotated_left: [4]T = D.rotateLeft(value, @intCast(count));
            const rotated_right: [4]T = D.rotateRight(value, @intCast(count));
            const shifted_left: [4]T = D.shiftLeft(value, @intCast(count));
            const shifted_right: [4]T = D.shiftRight(value, @intCast(count));
            for (bits, 0..) |b, i| {
                try std.testing.expectEqual(std.math.rotl(U, b, @as(Shift, @intCast(count))), @as(U, @bitCast(rotated_left[i])));
                try std.testing.expectEqual(std.math.rotr(U, b, @as(Shift, @intCast(count))), @as(U, @bitCast(rotated_right[i])));
                const scalar: T = @bitCast(b);
                try std.testing.expectEqual(scalar << @as(Shift, @intCast(count)), shifted_left[i]);
                try std.testing.expectEqual(scalar >> @as(Shift, @intCast(count)), shifted_right[i]);
            }
        }
    }
}

test "saturating and widening operations preserve integer boundaries" {
    const D = z.Block(i8, .{ .fixed = 4 });
    const a: D.V = .{ -128, -100, 100, 127 };
    const b: D.V = .{ -1, 100, 100, 1 };
    const added: [4]i8 = D.saturatingAdd(a, b);
    const subtracted: [4]i8 = D.saturatingSub(a, b);
    const magnitude: [4]i8 = D.saturatingAbs(a);
    const multiplied: [4]i16 = D.wideningMul(i16, a, b);
    const paired: [2]i16 = D.pairwiseWideningAdd(i16, a);
    try std.testing.expectEqualSlices(i8, &.{ -128, 0, 127, 127 }, &added);
    try std.testing.expectEqualSlices(i8, &.{ -127, -128, 0, 126 }, &subtracted);
    try std.testing.expectEqualSlices(i8, &.{ 127, 100, 100, 127 }, &magnitude);
    try std.testing.expectEqualSlices(i16, &.{ 128, -10000, 10000, 127 }, &multiplied);
    try std.testing.expectEqualSlices(i16, &.{ -228, 227 }, &paired);
}

test "floating operations define fused rounding NaNs zeros and rounding direction" {
    inline for (.{ f32, f64 }) |T| {
        const D = z.Block(T, .{ .fixed = 4 });
        const Bits = @Int(.unsigned, @bitSizeOf(T));
        const a: D.V = .{ std.math.nan(T), -0.0, 0.0, std.math.nan(T) };
        const b: D.V = .{ 2, 0.0, -0.0, std.math.nan(T) };
        const minimum: [4]T = D.minNumber(a, b);
        const maximum: [4]T = D.maxNumber(a, b);
        try std.testing.expectEqual(@as(T, 2), minimum[0]);
        try std.testing.expectEqual(@as(T, 2), maximum[0]);
        for (1..3) |i| {
            try std.testing.expectEqual(@as(Bits, 1) << (@bitSizeOf(T) - 1), @as(Bits, @bitCast(minimum[i])));
            try std.testing.expectEqual(@as(Bits, 0), @as(Bits, @bitCast(maximum[i])));
        }
        try std.testing.expect(std.math.isNan(minimum[3]) and std.math.isNan(maximum[3]));
        const values: D.V = .{ -1.5, -0.5, 0.5, 1.5 };
        const rounded: [4]T = D.round(values);
        const floored: [4]T = D.floor(values);
        const ceiled: [4]T = D.ceil(values);
        const truncated: [4]T = D.trunc(values);
        const roots: [4]T = D.sqrt(.{ 0, 1, 4, 9 });
        try std.testing.expectEqualSlices(T, &.{ -2, -1, 1, 2 }, &rounded);
        try std.testing.expectEqualSlices(T, &.{ -2, -1, 0, 1 }, &floored);
        try std.testing.expectEqualSlices(T, &.{ -1, 0, 1, 2 }, &ceiled);
        try std.testing.expectEqualSlices(T, &.{ -1, 0, 0, 1 }, &truncated);
        try std.testing.expectEqualSlices(T, &.{ 0, 1, 2, 3 }, &roots);
        const fused: [4]T = D.fusedMulAdd(.{ 1.000001, 3, -5, 0 }, .{ 1.000001, 7, 9, 3 }, .{ -1.000002, 2, 4, -0.0 });
        const aa = [_]T{ 1.000001, 3, -5, 0 };
        const bb = [_]T{ 1.000001, 7, 9, 3 };
        const cc = [_]T{ -1.000002, 2, 4, -0.0 };
        for (fused, 0..) |value, i| try std.testing.expectEqual(@as(Bits, @bitCast(@mulAdd(T, aa[i], bb[i], cc[i]))), @as(Bits, @bitCast(value)));
    }
}
