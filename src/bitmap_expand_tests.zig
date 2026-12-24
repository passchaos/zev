const std = @import("std");
const z = @import("root.zig");

test "expandBitmapInto preserves bits and sentinels for disjoint and prefix aliasing" {
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64, f32, f64 }) |T| {
        try checkShapes(T);
    }
}

fn checkShapes(comptime T: type) !void {
    const Bits = @Int(.unsigned, @bitSizeOf(T));
    const fill: T = @bitCast(@as(Bits, @truncate(0xfff8_0000_ffc1_2345)));
    const guard: T = @bitCast(@as(Bits, @truncate(0xa5a5_a5a5_a5a5_a5a5)));
    var random = std.Random.DefaultPrng.init(0x73ed);
    var bitmap: [138]u8 = undefined;
    var dense: [1082]T = undefined;
    var expected: [1081]T = undefined;
    var separate: [1083]T = undefined;
    var alias: [1083]T = undefined;
    for ([_]usize{ 0, 1, 7, 8, 9, 31, 32, 33, 63, 64, 65, 511, 512, 513, 1023, 1032, 1040, 1081 }) |size| {
        for (0..16) |offset| {
            for (0..4) |shape| {
                @memset(&bitmap, 0xbd);
                var count: usize = 0;
                for (expected[0..size], 0..) |*lane, i| {
                    const bit = offset + i;
                    const mask = @as(u8, 1) << @as(u3, @truncate(bit));
                    const set = switch (shape) {
                        0 => false,
                        1 => true,
                        2 => i < size / 3 or i >= size * 2 / 3,
                        else => random.random().boolean(),
                    };
                    if (set) {
                        bitmap[bit / 8] |= mask;
                        const value: T = @bitCast(random.random().int(Bits));
                        dense[count + 1] = value;
                        lane.* = value;
                        count += 1;
                    } else {
                        bitmap[bit / 8] &= ~mask;
                        lane.* = fill;
                    }
                }
                const bytes = (offset + size + 7) / 8;
                @memset(&separate, guard);
                @memset(&alias, guard);
                @memcpy(alias[1..][0..count], dense[1..][0..count]);
                try z.expandBitmapInto(T, dense[1..][0..count], bitmap[0..bytes], offset, separate[1..][0..size], fill);
                try z.expandBitmapInto(T, alias[1..][0..count], bitmap[0..bytes], offset, alias[1..][0..size], fill);
                for ([_][]const T{ &separate, &alias }) |result| {
                    try std.testing.expectEqualSlices(u8, std.mem.sliceAsBytes(expected[0..size]), std.mem.sliceAsBytes(result[1..][0..size]));
                    try std.testing.expectEqual(@as(Bits, @bitCast(guard)), @as(Bits, @bitCast(result[0])));
                    try std.testing.expectEqual(@as(Bits, @bitCast(guard)), @as(Bits, @bitCast(result[size + 1])));
                }
            }
        }
    }
}

test "expandBitmapInto exercises all mask bytes with a readable dense window" {
    inline for (.{ u32, u64 }) |T| try checkMaskBytes(T);
}

fn checkMaskBytes(comptime T: type) !void {
    var bitmap: [260]u8 = @splat(0xff);
    for (bitmap[4..], 0..) |*bits, i| bits.* = @intCast(i);
    const fill: T = @truncate(@as(u64, 0xfff8_0000_ffc1_2345));
    var output: [bitmap.len * 8]T = @splat(0xa5a5a5a5);
    var expected: [output.len]T = @splat(fill);
    var count: usize = 0;
    for (&expected, 0..) |*value, i| {
        if (bitmap[i / 8] & (@as(u8, 1) << @as(u3, @truncate(i))) == 0) continue;
        output[count] = @as(T, @intCast(count)) *% @as(T, @truncate(@as(u64, 0xb387_a410_91e3_4f25)));
        value.* = output[count];
        count += 1;
    }
    try z.expandBitmapInto(T, output[0..count], &bitmap, 0, &output, fill);
    try std.testing.expectEqualSlices(T, &expected, &output);
}

test "expandBitmapInto rejects invalid ranges population and overlap without writing" {
    const Error = error{ BitmapOutOfBounds, LengthMismatch, Overlap };
    var dst: [12]u8 = @splat(0xf0);
    const original = dst;
    const src = [_]u8{ 11, 12, 13, 14 };
    const bitmap = [_]u8{0xf0};
    try std.testing.expectError(Error.BitmapOutOfBounds, z.expandBitmapInto(u8, &src, &bitmap, 1, dst[0..8], 0));
    try std.testing.expectError(Error.BitmapOutOfBounds, z.expandBitmapInto(u8, &src, &bitmap, std.math.maxInt(usize), dst[0..8], 0));
    try std.testing.expectError(Error.LengthMismatch, z.expandBitmapInto(u8, src[0..3], &bitmap, 0, dst[0..8], 0));
    try std.testing.expectError(Error.LengthMismatch, z.expandBitmapInto(u8, &src, &bitmap, 0, dst[0..0], 0));
    try std.testing.expectError(Error.Overlap, z.expandBitmapInto(u8, dst[1..5], &bitmap, 0, dst[2..10], 0));
    try std.testing.expectError(Error.Overlap, z.expandBitmapInto(u8, &src, dst[0..1], 0, dst[0..8], 0));
    try std.testing.expectEqualSlices(u8, &original, &dst);
    try z.expandBitmapInto(u8, &.{}, &.{}, std.math.maxInt(usize), dst[0..0], 0);
}

test "expandBitmapInto works at comptime" {
    const result = comptime blk: {
        var output: [4]i32 = .{ 5, 7, 0, 0 };
        z.expandBitmapInto(i32, output[0..2], &.{0b1011_0101}, 0, &output, -1) catch unreachable;
        break :blk output;
    };
    try std.testing.expectEqualSlices(i32, &.{ 5, -1, 7, -1 }, &result);

    const overlap = comptime blk: {
        var output: [4]u8 = @splat(0b1010);
        z.expandBitmapInto(u8, &.{ 5, 7 }, output[2..3], 0, &output, 0) catch |err| break :blk err;
        unreachable;
    };
    try std.testing.expectEqual(error.Overlap, overlap);
}

test "expandBitmapInto population mismatches preserve output across word boundaries" {
    var bitmap: [132]u8 = undefined;
    var src: [1042]u8 = @splat(0x39);
    var dst: [1042]u8 = @splat(0xa5);
    const original = dst;
    for ([_]usize{ 1, 7, 8, 9, 63, 64, 65, 71, 72, 73, 127, 128, 129, 1023, 1033 }) |len| {
        for (0..8) |offset| {
            for (0..3) |shape| {
                // Bits outside the logical window are deliberately set.
                @memset(&bitmap, 0xff);
                var count: usize = 0;
                for (0..len) |i| {
                    const selected = switch (shape) {
                        0 => i == len / 2,
                        1 => i != len / 2,
                        else => (i * 73 + 19) % 7 < 3,
                    };
                    const bit = offset + i;
                    const mask = @as(u8, 1) << @as(u3, @truncate(bit));
                    if (!selected) bitmap[bit / 8] &= ~mask;
                    count += @intFromBool(selected);
                }
                const bytes = bitmap[0 .. (offset + len + 7) / 8];
                // Include the uniform fast-path claims (zero and len), as well
                // as counts just above and below the independent bit count.
                for ([_]usize{ 0, len, count -| 1, count + 1 }) |claimed| {
                    if (claimed == count) continue;
                    try std.testing.expectError(error.LengthMismatch, z.expandBitmapInto(u8, src[0..claimed], bytes, offset, dst[1..][0..len], 0));
                    try std.testing.expectEqualSlices(u8, &original, &dst);
                }
            }
        }
    }
}
