const std = @import("std");
const kernels = @import("intrinsics_examples");

test "hex kernel preserves exact tails and surrounding sentinels" {
    var source: [80]u8 = undefined;
    for (&source, 0..) |*value, i| value.* = @truncate(i * 73 + 11);
    for (0..8) |offset| for (0..66) |length| {
        const input = source[offset..][0..length];
        var output: [132]u8 = @splat(0xcc);
        try std.testing.expectEqual(length * 2, try kernels.hex(input, output[1..][0 .. length * 2]));
        for (input, 0..) |value, i| {
            const alphabet = "0123456789abcdef";
            try std.testing.expectEqual(alphabet[value / 16], output[i * 2 + 1]);
            try std.testing.expectEqual(alphabet[value % 16], output[i * 2 + 2]);
        }
        try std.testing.expectEqual(@as(u8, 0xcc), output[0]);
        try std.testing.expectEqual(@as(u8, 0xcc), output[length * 2 + 1]);
    };
    var small: [1]u8 = .{0xcc};
    try std.testing.expectError(error.OutputTooSmall, kernels.hex(source[0..1], &small));
    try std.testing.expectEqual(@as(u8, 0xcc), small[0]);
}

test "gain blend PCM conversion and quantization match their scalar contracts" {
    var a: [80]u16 = undefined;
    var b: [80]u16 = undefined;
    var pcm: [80]i16 = undefined;
    for (0..80) |i| {
        a[i] = @truncate(i * 8191);
        b[i] = @truncate(65535 - i * 709);
        pcm[i] = @bitCast(a[i]);
    }
    for (0..8) |offset| for (0..66) |length| {
        const left = a[offset..][0..length];
        const right = b[offset..][0..length];
        var output: [68]u16 = @splat(0xcafe);
        inline for (.{ 0, 1, 32768, 65535 }) |gain| {
            try kernels.gainBlend(left, right, gain, output[1..][0..length]);
            for (0..length) |i| {
                const aa = @as(u32, left[i]) * gain / 65536;
                const bb = @as(u32, right[i]) * gain / 65536;
                try std.testing.expectEqual(@as(u16, @intCast((aa + bb + 1) / 2)), output[i + 1]);
            }
        }
        try std.testing.expectEqual(@as(u16, 0xcafe), output[0]);
        try std.testing.expectEqual(@as(u16, 0xcafe), output[length + 1]);
        var floats: [68]f32 = @splat(12345);
        try kernels.pcmToFloat(pcm[offset..][0..length], floats[1..][0..length]);
        for (0..length) |i| try std.testing.expectEqual(@as(f32, @floatFromInt(pcm[offset + i])) / 32768.0, floats[i + 1]);
        try std.testing.expectEqual(@as(f32, 12345), floats[0]);
        try std.testing.expectEqual(@as(f32, 12345), floats[length + 1]);
    };
    const values = [_]f32{ -std.math.inf(f32), -1, -0.0, 0, 0.5, 1, 2, std.math.inf(f32), std.math.nan(f32), 0.25, 0.75 };
    const expected = [_]u8{ 0, 0, 0, 0, 128, 255, 255, 255, 0, 64, 191 };
    for (0..values.len + 1) |length| {
        var bytes: [13]u8 = @splat(0xcc);
        try kernels.quantize(values[0..length], bytes[1..][0..length]);
        try std.testing.expectEqualSlices(u8, expected[0..length], bytes[1..][0..length]);
        try std.testing.expectEqual(@as(u8, 0xcc), bytes[0]);
        try std.testing.expectEqual(@as(u8, 0xcc), bytes[length + 1]);
    }
}
