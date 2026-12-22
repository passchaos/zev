const std = @import("std");
const sample = @import("interleaved_examples");

test "layout consumer RGB exact in-place and partial frames" {
    for (0..66) |frames| {
        var source: [200]u8 = undefined;
        var output: [200]u8 = @splat(0xee);
        for (&source, 0..) |*v, i| v.* = @truncate(i * 29 + 7);
        const bytes = frames * 3;
        const src = source[1..][0 .. bytes + 1];
        const dst = output[1..][0 .. bytes + 1];
        try std.testing.expectEqual(bytes, sample.swapRgb(src, dst));
        for (0..frames) |i| for (0..3) |channel| {
            try std.testing.expectEqual(src[i * 3 + 2 - channel], dst[i * 3 + channel]);
        };
        try std.testing.expectEqual(@as(u8, 0xee), output[bytes + 1]);
        var inplace = source;
        const slice = inplace[1..][0 .. bytes + 1];
        try std.testing.expectEqual(bytes, sample.swapRgb(slice, slice));
        try std.testing.expectEqualSlices(u8, dst[0..bytes], slice[0..bytes]);
        try std.testing.expectEqual(source[bytes + 1], inplace[bytes + 1]);
    }
}

test "layout consumer stereo capacity offsets and every tail" {
    var left: [67]f32 = undefined;
    var right: [67]f32 = undefined;
    for (&left, &right, 0..) |*a, *b, i| {
        a.* = @floatFromInt(i + 1);
        b.* = -@as(f32, @floatFromInt(i + 1));
    }
    for (0..66) |frames| {
        var out: [134]f32 = @splat(999);
        const dst = out[1..][0 .. frames * 2 + 1];
        const written = sample.stereo(left[1..], right[1..], dst);
        try std.testing.expectEqual(frames * 2, written);
        for (0..frames) |i| {
            try std.testing.expectEqual(left[i + 1], dst[i * 2]);
            try std.testing.expectEqual(right[i + 1], dst[i * 2 + 1]);
        }
        try std.testing.expectEqual(@as(f32, 999), out[0]);
        for (out[1 + written ..]) |v| try std.testing.expectEqual(@as(f32, 999), v);
    }
}

test "layout consumer RGBA preserves alpha and handles unequal capacity" {
    var input: [271]u8 = undefined;
    for (&input, 0..) |*v, i| v.* = @truncate(i * 43 + 17);
    for (0..66) |frames| {
        var out: [271]u8 = @splat(0xcc);
        const written = sample.swapRgba(input[1..], out[1..][0 .. frames * 4 + 3]);
        try std.testing.expectEqual(frames * 4, written);
        for (0..frames) |i| {
            try std.testing.expectEqual(input[1 + i * 4 + 2], out[1 + i * 4]);
            try std.testing.expectEqual(input[1 + i * 4 + 1], out[1 + i * 4 + 1]);
            try std.testing.expectEqual(input[1 + i * 4], out[1 + i * 4 + 2]);
            try std.testing.expectEqual(input[1 + i * 4 + 3], out[1 + i * 4 + 3]);
        }
        for (out[1 + written ..]) |v| try std.testing.expectEqual(@as(u8, 0xcc), v);
        var inplace = input;
        const slice = inplace[1..][0 .. frames * 4 + 3];
        try std.testing.expectEqual(written, sample.swapRgba(slice, slice));
        try std.testing.expectEqualSlices(u8, out[1..][0..written], slice[0..written]);
        try std.testing.expectEqualSlices(u8, input[1 + written ..], inplace[1 + written ..]);
    }
}

test "layout consumer RGBA exact memory at protected pages" {
    const builtin = @import("builtin");
    if (builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const input = try std.posix.mmap(null, page * 2, .{ .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(input);
    const output = try std.posix.mmap(null, page * 2, .{ .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(output);
    if (std.posix.system.mprotect(@ptrCast(@alignCast(input.ptr + page)), page, .{}) != 0 or
        std.posix.system.mprotect(@ptrCast(@alignCast(output.ptr + page)), page, .{}) != 0) return error.ProtectFailed;
    for (0..67) |frames| {
        const bytes = frames * 4;
        const src = input[page - bytes .. page];
        const dst = output[page - bytes .. page];
        for (src, 0..) |*v, i| v.* = @truncate(i * 43 + 17);
        @memset(output[0..page], 0xcc);
        try std.testing.expectEqual(bytes, sample.swapRgba(src, dst));
        for (0..frames) |i| {
            try std.testing.expectEqualSlices(u8, &.{ src[i * 4 + 2], src[i * 4 + 1], src[i * 4], src[i * 4 + 3] }, dst[i * 4 ..][0..4]);
        }
        try std.testing.expectEqual(@as(u8, 0xcc), output[page - bytes - 1]);
    }
}
