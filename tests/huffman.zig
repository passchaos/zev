const std = @import("std");
const one = @import("one");
const experiment = @import("experiment");
const fixture = @import("fixture");
const corpus = @import("corpus");

test "single-version Huffman plans stay direct and reject an unbuilt profile" {
    try std.testing.expect(one.Manifest.mode == .direct);
    try std.testing.expectEqual(@as(usize, 0), @sizeOf(one.Plan));
    const plan = try one.resolve(std.testing.io, .{ .pick = .available });
    try std.testing.expectEqual(one.Profile.base, plan.explain(.huffman, 65536).selected);
    try std.testing.expectError(error.UnavailableProfile, one.resolve(std.testing.io, .{ .require = .{ .huffman = .x86_v3 } }));
}

test "real Vort x2 kernels match independent bits and preserve offset tails" {
    const single = try one.resolve(std.testing.io, .{ .pick = .available });
    const available = try experiment.resolve(std.testing.io, .{ .pick = .available });
    const planned = try experiment.resolve(std.testing.io, .{});
    try std.testing.expectEqual(experiment.Profile.base, planned.explain(.huffman, 65536).selected);
    for ([_]bool{ false, true }) |wide| for ([_]usize{ 0, 3, 4, 6, 7, 8, 9, 15, 16, 17, 31, 32, 33, 63, 64, 65, 127, 128, 129, 511, 512, 513, 4096, 65536 }) |length| {
        const input = try fixture.make(std.testing.allocator, length, wide);
        defer input.deinit(std.testing.allocator);
        const oracle = try std.testing.allocator.alloc(u8, length);
        defer std.testing.allocator.free(oracle);
        try fixture.oracle(input.weights, input.streams, input.lengths, oracle);
        try std.testing.expectEqualSlices(u8, input.expected, oracle);
        const memory = try std.testing.allocator.alloc(u8, input.streams.len + 8);
        defer std.testing.allocator.free(memory);
        const output = try std.testing.allocator.alloc(u8, length + 2);
        defer std.testing.allocator.free(output);
        for (0..8) |offset| {
            @memcpy(memory[offset..][0..input.streams.len], input.streams);
            const streams = memory[offset..][0..input.streams.len];
            inline for (0..4) |mode| {
                @memset(output, 0xcc);
                const count = switch (mode) {
                    0 => one.direct.huffman(input.weights, streams, &input.lengths, output[1..][0..length]),
                    1 => single.huffman(input.weights, streams, &input.lengths, output[1..][0..length]),
                    2 => available.huffman(input.weights, streams, &input.lengths, output[1..][0..length]),
                    else => planned.huffman(input.weights, streams, &input.lengths, output[1..][0..length]),
                };
                try std.testing.expectEqual(length, count);
                try std.testing.expectEqualSlices(u8, oracle, output[1..][0..length]);
                try std.testing.expectEqual(@as(u8, 0xcc), output[0]);
                try std.testing.expectEqual(@as(u8, 0xcc), output[length + 1]);
            }
        }
    };
}

test "Huffman invalid geometry and metadata reject before output writes" {
    const plan = try one.resolve(std.testing.io, .{});
    var output: [32]u8 = @splat(0xcc);
    const weights = [_]u8{ 130, 0x11, 0x20 };
    try std.testing.expectEqual(@as(usize, 0), plan.huffman(&weights, &.{ 1, 1, 1, 1 }, &.{ 1, 1, 1 }, &output));
    try std.testing.expectEqual(@as(usize, 0), plan.huffman(&weights, &.{ 1, 1, 1, 1 }, &.{ 1, 1, 1, 2 }, &output));
    try std.testing.expectEqual(@as(usize, 0), plan.huffman(&weights, &.{ 1, 1, 1, 1 }, &.{ 1, 1, 1, 1 }, output[0..5]));
    for (0..weights.len) |len| try std.testing.expectEqual(@as(usize, 0), plan.huffman(weights[0..len], &.{ 1, 1, 1, 1 }, &.{ 1, 1, 1, 1 }, &output));
    try std.testing.expectEqual(@as(usize, 0), plan.huffman(&.{ 128, 0 }, &.{ 1, 1, 1, 1 }, &.{ 1, 1, 1, 1 }, &output));
    for (output) |byte| try std.testing.expectEqual(@as(u8, 0xcc), byte);
}

test "real compressed FSE-weight literals match scalar bits and independent Zstd" {
    const single = try one.resolve(std.testing.io, .{ .pick = .available });
    const available = try experiment.resolve(std.testing.io, .{ .pick = .available });
    for (corpus.cases) |input| {
        const expected = try std.testing.allocator.alloc(u8, input.output_bytes);
        defer std.testing.allocator.free(expected);
        const actual = try std.testing.allocator.alloc(u8, input.output_bytes + 2);
        defer std.testing.allocator.free(actual);
        fixture.oracle(input.weights, input.streams, input.lengths, expected) catch |err| {
            std.debug.print("Huffman case={s} phase=oracle error={s}\n", .{ input.name, @errorName(err) });
            return err;
        };
        @memset(actual, 0xcc);
        try std.testing.expectEqual(expected.len, single.huffman(input.weights, input.streams, &input.lengths, actual[1..][0..expected.len]));
        try std.testing.expectEqualSlices(u8, expected, actual[1..][0..expected.len]);
        try std.testing.expectEqual(expected.len, available.huffman(input.weights, input.streams, &input.lengths, actual[1..][0..expected.len]));
        try std.testing.expectEqualSlices(u8, expected, actual[1..][0..expected.len]);
        try std.testing.expectEqual(@as(u8, 0xcc), actual[0]);
        try std.testing.expectEqual(@as(u8, 0xcc), actual[expected.len + 1]);
        var reader = std.Io.Reader.fixed(input.frame);
        const window = try std.testing.allocator.alloc(u8, 256 * 1024);
        defer std.testing.allocator.free(window);
        const restored = try std.testing.allocator.alloc(u8, input.input.len);
        defer std.testing.allocator.free(restored);
        var decoded = std.compress.zstd.Decompress.init(&reader, window, .{ .window_len = 128 * 1024 });
        decoded.reader.readSliceAll(restored) catch |err| {
            std.debug.print("Huffman case={s} phase=frame error={s} decoder_error={any}\n", .{ input.name, @errorName(err), decoded.err });
            return err;
        };
        try std.testing.expectEqualSlices(u8, input.input, restored);
    }
}
