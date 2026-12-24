const std = @import("std");
const z = @import("root.zig");

test "compressBitmapInto preserves order bits and unused capacity" {
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64, f32, f64 }) |T| {
        const Bits = @Int(.unsigned, @bitSizeOf(T));
        var random = std.Random.DefaultPrng.init(0xea43);
        var src: [273]T = undefined;
        var bitmap: [36]u8 = undefined;
        for (&src) |*value| value.* = @bitCast(random.random().int(Bits));
        for ([_]usize{ 0, 1, 7, 8, 9, 31, 32, 33, 63, 64, 65, 127, 273 }) |len| {
            for (0..16) |offset| {
                for (0..4) |shape| {
                    @memset(&bitmap, 0xbd);
                    for (0..len) |i| {
                        const bit = offset + i;
                        const mask = @as(u8, 1) << @as(u3, @truncate(bit));
                        const set = switch (shape) {
                            0 => false,
                            1 => true,
                            2 => i < 3 * len / 4,
                            else => random.random().boolean(),
                        };
                        if (set) bitmap[bit / 8] |= mask else bitmap[bit / 8] &= ~mask;
                    }
                    try check(T, src[0..len], bitmap[0 .. (offset + len + 7) / 8], offset);
                }
            }
        }
    }
}

test "compressBitmapInto packs all mask bytes and copies long valid runs" {
    var bitmap: [300]u8 = @splat(0xff);
    for (bitmap[4..][0..256], 0..) |*bits, i| bits.* = @intCast(i);
    @memset(bitmap[275..292], 0);
    inline for (.{ u8, i8, u16, i16, u32, u64 }) |T| {
        const Bits = @Int(.unsigned, @bitSizeOf(T));
        var src: [bitmap.len * 8]T = undefined;
        for (&src, 0..) |*value, i| value.* = @bitCast(@as(Bits, @truncate(i)) *% @as(Bits, @truncate(@as(u64, 0xb387_a410_91e3_4f25))));
        try check(T, &src, &bitmap, 0);
    }
}

fn check(comptime T: type, src: []const T, bitmap: []const u8, offset: usize) !void {
    const guard: T = @bitCast(@as(@Int(.unsigned, @bitSizeOf(T)), @truncate(0xdead_beef_dead_beef)));
    var expected: [2400]T = undefined;
    var count: usize = 0;
    for (src, 0..) |value, i| {
        const bit = offset + i;
        if (bitmap[bit / 8] >> @as(u3, @truncate(bit)) & 1 == 0) continue;
        expected[count] = value;
        count += 1;
    }
    // Capacity is not the written extent. Exercise exact and roomy slices in
    // both layouts, restoring the complete input before each in-place call.
    for ([_]usize{ count, src.len, src.len + 1 }) |capacity| {
        var separate: [2402]T = @splat(guard);
        var alias: [2402]T = @splat(guard);
        @memcpy(alias[1..][0..src.len], src);
        var separate_expected = separate;
        var alias_expected = alias;
        @memcpy(separate_expected[1..][0..count], expected[0..count]);
        @memcpy(alias_expected[1..][0..count], expected[0..count]);
        try std.testing.expectEqual(count, try z.compressBitmapInto(T, src, bitmap, offset, separate[1..][0..capacity]));
        try std.testing.expectEqual(count, try z.compressBitmapInto(T, alias[1..][0..src.len], bitmap, offset, alias[1..][0..capacity]));
        // Byte comparisons preserve NaN payloads and signed zero, including
        // the original in-place suffix and storage beyond declared capacity.
        try std.testing.expectEqualSlices(u8, std.mem.asBytes(&separate_expected), std.mem.asBytes(&separate));
        try std.testing.expectEqualSlices(u8, std.mem.asBytes(&alias_expected), std.mem.asBytes(&alias));
    }
}

test "compressBitmapInto validates before writing and supports compile-time aliases" {
    const source = [_]u8{ 11, 12, 13, 14 };
    var dst: [10]u8 = @splat(0x5f);
    const original = dst;
    try std.testing.expectError(error.BitmapOutOfBounds, z.compressBitmapInto(u8, &source, &.{0xf0}, 5, &dst));
    try std.testing.expectError(error.BitmapOutOfBounds, z.compressBitmapInto(u8, &source, &.{0xf0}, std.math.maxInt(usize), &dst));
    try std.testing.expectError(error.InsufficientCapacity, z.compressBitmapInto(u8, &source, &.{0x05}, 0, dst[0..1]));
    try std.testing.expectError(error.Overlap, z.compressBitmapInto(u8, dst[2..6], &.{0x05}, 0, dst[1..]));
    try std.testing.expectError(error.Overlap, z.compressBitmapInto(u8, dst[0..4], &.{0x05}, 0, dst[1..]));
    try std.testing.expectError(error.Overlap, z.compressBitmapInto(u8, &source, dst[1..2], 0, &dst));
    try std.testing.expectEqualSlices(u8, &original, &dst);
    try std.testing.expectEqual(0, try z.compressBitmapInto(u8, &.{}, &.{}, std.math.maxInt(usize), &dst));

    const result = comptime blk: {
        var data = [_]u8{ 5, 7, 9, 11, 0b1010 };
        const count = z.compressBitmapInto(u8, data[0..4], data[4..5], 0, &data) catch unreachable;
        if (count != 2) unreachable;
        break :blk data;
    };
    try std.testing.expectEqualSlices(u8, &.{ 7, 11, 9, 11, 0b1010 }, &result);
    @memcpy(dst[2..6], &source);
    try std.testing.expectEqual(1, try z.compressBitmapInto(u8, dst[2..6], &.{0x08}, 0, &dst));
    try std.testing.expectEqualSlices(u8, &.{ 14, 0x5f, 11, 12, 13, 14 }, dst[0..6]);
}

test "32-bit bulk bitmap compress matches scalar reference across prefetch boundaries and alignments" {
    const alloc = std.testing.allocator;
    const lengths = [_]usize{ 159, 160, 161, 192, 255, 257, 523 };
    for (lengths) |len| {
        const src = try alloc.alloc(u32, len + 8);
        defer alloc.free(src);
        const expected = try alloc.alloc(u32, len);
        defer alloc.free(expected);
        const out_buf = try alloc.alloc(u32, len + 10);
        defer alloc.free(out_buf);
        const bitmap = try alloc.alloc(u8, (len + 23) / 8);
        defer alloc.free(bitmap);
        for (src, 0..) |*v, i| v.* = @truncate(i *% 2654435761 +% 17);
        for ([_]usize{ 0, 1, 7, 13 }) |bit_offset| {
            for ([_]usize{ 0, 1, 3, 7 }) |dst_shift| {
                for (bitmap, 0..) |*b, i| b.* = @truncate((i *% 73 +% bit_offset *% 19 +% dst_shift *% 7) ^ 0xa5);
                var count: usize = 0;
                for (0..len) |i| {
                    const bit = bit_offset + i;
                    if ((bitmap[bit / 8] & (@as(u8, 1) << @intCast(bit % 8))) != 0) {
                        expected[count] = src[i];
                        count += 1;
                    }
                }
                const sentinel: u32 = 0x55aa33cc;
                @memset(out_buf, sentinel);
                const dst = out_buf[dst_shift + 1 ..][0..len];
                try std.testing.expectEqual(count, try z.compressBitmapInto(u32, src[0..len], bitmap, bit_offset, dst));
                try std.testing.expectEqualSlices(u32, expected[0..count], dst[0..count]);
                for (dst[count..]) |v| try std.testing.expectEqual(sentinel, v);
                try std.testing.expectEqual(sentinel, out_buf[dst_shift]);
                try std.testing.expectEqual(sentinel, out_buf[dst_shift + 1 + len]);
                @memcpy(dst, src[0..len]);
                try std.testing.expectEqual(count, try z.compressBitmapInto(u32, dst, bitmap, bit_offset, dst));
                try std.testing.expectEqualSlices(u32, expected[0..count], dst[0..count]);
                try std.testing.expectEqualSlices(u32, src[count..len], dst[count..len]);
            }
        }
    }
}

test "narrow (u8/i8/u16/i16) bulk bitmap compress matches scalar across alignments, offsets, runs, and comptime" {
    const alloc = std.testing.allocator;
    inline for (.{ u8, i8, u16, i16 }) |T| {
        const Bits = @Int(.unsigned, @bitSizeOf(T));
        const sentinel: T = @bitCast(@as(Bits, @truncate(0x55aa)));

        // Comptime check for each narrow element type (disjoint + in-place + error).
        const ct = comptime blk: {
            var buf: [10]T = .{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 };
            const bmp = [_]u8{ 0b1011_0100, 0b0000_0011 };
            var out: [10]T = @splat(0);
            const n1 = z.compressBitmapInto(T, buf[0..8], &bmp, 1, &out) catch unreachable;
            const n2 = z.compressBitmapInto(T, buf[0..8], &bmp, 1, &buf) catch unreachable;
            if (n1 != n2 or n1 != 5) unreachable;
            for (0..n1) |k| if (out[k] != buf[k]) unreachable;
            break :blk out[0..5].*;
        };
        try std.testing.expectEqualSlices(T, &.{ 2, 4, 5, 7, 8 }, &ct);

        // Error checks leave dst untouched for each narrow type.
        var err_dst: [10]T = @splat(sentinel);
        const err_orig = err_dst;
        const err_src = [_]T{ 1, 2, 3, 4 };
        try std.testing.expectError(error.BitmapOutOfBounds, z.compressBitmapInto(T, &err_src, &.{0xff}, 5, &err_dst));
        try std.testing.expectError(error.InsufficientCapacity, z.compressBitmapInto(T, &err_src, &.{0x0f}, 0, err_dst[0..3]));
        try std.testing.expectError(error.Overlap, z.compressBitmapInto(T, err_dst[1..5], &.{0x0f}, 0, err_dst[0..6]));
        try std.testing.expectEqualSlices(T, &err_orig, &err_dst);

        const lengths = [_]usize{ 7, 8, 9, 31, 32, 33, 63, 64, 65, 523, 4133 };
        for (lengths) |len| {
            const src = try alloc.alloc(T, len + 8);
            defer alloc.free(src);
            const expected = try alloc.alloc(T, len);
            defer alloc.free(expected);
            const out_buf = try alloc.alloc(T, len + 40);
            defer alloc.free(out_buf);
            const bitmap = try alloc.alloc(u8, (len + 23) / 8);
            defer alloc.free(bitmap);
            for (src, 0..) |*v, i| v.* = @bitCast(@as(Bits, @truncate(i *% 2654435761 +% 17)));
            for ([_]usize{ 0, 1, 3, 7, 13 }) |bit_offset| {
                for ([_]usize{ 0, 1, 7, 15, 31 }) |dst_shift| {
                    for (0..3) |shape| {
                        for (bitmap, 0..) |*b, i| {
                            b.* = switch (shape) {
                                0 => @truncate((i *% 73 +% bit_offset *% 19 +% dst_shift *% 7) ^ 0xa5),
                                1 => if ((i / 16) % 2 == 0) 0xff else 0x00,
                                else => if (i % 13 == 0) 0x81 else 0x00,
                            };
                        }
                        var count: usize = 0;
                        for (0..len) |i| {
                            const bit = bit_offset + i;
                            if ((bitmap[bit / 8] & (@as(u8, 1) << @intCast(bit % 8))) != 0) {
                                expected[count] = src[i];
                                count += 1;
                            }
                        }
                        @memset(out_buf, sentinel);
                        const dst = out_buf[dst_shift + 1 ..][0..len];
                        try std.testing.expectEqual(count, try z.compressBitmapInto(T, src[0..len], bitmap, bit_offset, dst));
                        try std.testing.expectEqualSlices(T, expected[0..count], dst[0..count]);
                        for (dst[count..]) |v| try std.testing.expectEqual(sentinel, v);
                        try std.testing.expectEqual(sentinel, out_buf[dst_shift]);
                        try std.testing.expectEqual(sentinel, out_buf[dst_shift + 1 + len]);

                        // Exact capacity (dst.len == count) and in-place alias.
                        @memset(out_buf, sentinel);
                        const exact = out_buf[dst_shift + 1 ..][0..count];
                        try std.testing.expectEqual(count, try z.compressBitmapInto(T, src[0..len], bitmap, bit_offset, exact));
                        try std.testing.expectEqualSlices(T, expected[0..count], exact);
                        try std.testing.expectEqual(sentinel, out_buf[dst_shift]);
                        try std.testing.expectEqual(sentinel, out_buf[dst_shift + 1 + count]);

                        @memcpy(dst, src[0..len]);
                        try std.testing.expectEqual(count, try z.compressBitmapInto(T, dst, bitmap, bit_offset, dst));
                        try std.testing.expectEqualSlices(T, expected[0..count], dst[0..count]);
                        try std.testing.expectEqualSlices(T, src[count..len], dst[count..len]);
                    }
                }
            }
        }
    }
}
