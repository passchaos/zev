const std = @import("std");
const Window = @import("bitmap_window.zig").Window;

fn population(bytes: []const u8) !usize {
    return (try Window.checked(bytes, 0, bytes.len * 8)).population();
}

// Deliberately count individual bits, independently of word and SIMD reductions.
fn reference(bitmap: []const u8, offset: usize, len: usize) usize {
    var count: usize = 0;
    for (offset..offset + len) |bit|
        count += (bitmap[bit / 8] >> @as(u3, @truncate(bit))) & 1;
    return count;
}

fn checkWindow(bitmap: []const u8, offset: usize, len: usize) !void {
    const window = try Window.checked(bitmap, offset, len);
    const end = offset + len;
    try std.testing.expectEqual(bitmap.ptr + offset / 8, window.bytes.ptr);
    try std.testing.expectEqual((end + 7) / 8 - offset / 8, window.bytes.len);
    try std.testing.expectEqual(@as(u3, @truncate(offset)), window.start);
    try std.testing.expectEqual(@as(u3, @truncate(end)), window.end);
    const tail: u8 = if (end % 8 == 0) 0xff else @intCast((@as(u16, 1) << @as(u4, @intCast(end % 8))) - 1);
    try std.testing.expectEqual(tail, window.tailMask());
    try std.testing.expectEqual(reference(bitmap, offset, len), window.population());
}

test "bitmap window validates nonempty ranges and arithmetic overflow" {
    const bitmap = [_]u8{ 0x95, 0x36, 0xe1 };
    // Empty logical ranges are handled by callers, not population().
    try checkWindow(&bitmap, 0, 24);
    try checkWindow(&bitmap, 23, 1);
    try checkWindow(&bitmap, 8, 16);
    try std.testing.expectError(error.BitmapOutOfBounds, Window.checked(&.{}, 0, 1));
    try std.testing.expectError(error.BitmapOutOfBounds, Window.checked(&bitmap, 0, 25));
    try std.testing.expectError(error.BitmapOutOfBounds, Window.checked(&bitmap, 23, 2));
    try std.testing.expectError(error.BitmapOutOfBounds, Window.checked(&bitmap, 24, 1));
    try std.testing.expectError(error.BitmapOutOfBounds, Window.checked(&bitmap, std.math.maxInt(usize), 1));
    try std.testing.expectError(error.BitmapOutOfBounds, Window.checked(&bitmap, 1, std.math.maxInt(usize)));
    try std.testing.expectError(error.BitmapOutOfBounds, Window.checked(&bitmap, std.math.maxInt(usize) - 7, 7));
}

test "bitmap window exhausts single-byte head and tail masks" {
    for (0..256) |value| {
        const bitmap = [_]u8{ 0xff, @intCast(value), 0xff };
        for (0..8) |start| {
            for (1..9 - start) |len| {
                try checkWindow(bitmap[0..2], 8 + start, len);
            }
        }
    }
}

test "bitmap window interior covers scalar overlap SIMD thresholds and unaligned slices" {
    var random = std.Random.DefaultPrng.init(0x721c_ba05);
    var storage: [1065]u8 = undefined;
    // Every scalar remainder and every tail length after the first SIMD batch;
    // larger values also exercise multiple accumulated batches.
    for (0..3) |shape| {
        switch (shape) {
            0 => @memset(&storage, 0),
            1 => @memset(&storage, 0xff),
            else => random.random().bytes(&storage),
        }
        for (0..32) |alignment| {
            for (0..264) |len| {
                const bytes = storage[alignment..][0 .. len + 2];
                try std.testing.expectEqual(reference(bytes, 0, bytes.len * 8), try population(bytes));
            }
            for ([_]usize{ 383, 384, 385, 511, 512, 513, 1023, 1024, 1031 }) |len| {
                const bytes = storage[alignment..][0 .. len + 2];
                try std.testing.expectEqual(reference(bytes, 0, bytes.len * 8), try population(bytes));
            }
        }
    }
}

test "bitmap window interior skips zero prefixes without losing first batch or scalar tail" {
    var storage: [1035]u8 = undefined;
    for ([_]usize{ 127, 128, 129, 255, 256, 257, 383, 384, 385, 1024, 1031 }) |len| {
        const window = storage[1..][0 .. len + 2];
        const bytes = window[1..][0..len];
        @memset(&storage, 0xff);
        @memset(window, 0);
        try std.testing.expectEqual(@as(usize, 0), try population(window));
        // A lone bit visits all four vectors and both sides of each batch edge.
        for (0..len) |first| {
            bytes[first] = @as(u8, 1) << @as(u3, @truncate(first));
            try std.testing.expectEqual(@as(usize, 1), try population(window));
            bytes[first] = 0;
        }
        // After the zero-prefix loop stops, later zero batches must not stop counting.
        for ([_]usize{ 0, 127, 128, 255, 256, 383, 384, 1023 }) |first| {
            if (first >= len) continue;
            @memset(bytes, 0);
            bytes[first] = 0xff;
            bytes[len - 1] |= 0x81;
            try std.testing.expectEqual(reference(bytes, 0, len * 8), try population(window));
            @memset(bytes[first..], 0xff);
            try std.testing.expectEqual((len - first) * 8, try population(window));
        }
    }
}

test "bitmap window covers all bit offsets and tails around interior thresholds" {
    var random = std.Random.DefaultPrng.init(0x17a2_995b);
    var bitmap: [524]u8 = undefined;
    for (0..3) |shape| {
        switch (shape) {
            0 => @memset(&bitmap, 0),
            1 => @memset(&bitmap, 0xff),
            else => random.random().bytes(&bitmap),
        }
        for (0..24) |offset| {
            for ([_]usize{ 0, 1, 7, 8, 9, 15, 16, 17, 126, 127, 128, 129, 254, 255, 256, 257, 510, 511, 512 }) |interior| {
                for (1..9) |tail_bits| {
                    const len = 8 - offset % 8 + interior * 8 + tail_bits;
                    // Supply exactly the checked byte extent, without extra tail padding.
                    const end = (offset + len + 7) / 8;
                    try checkWindow(bitmap[0..end], offset, len);
                }
            }
        }
    }
}

test "bitmap window population supports compile-time scalar fallback above SIMD threshold" {
    comptime {
        @setEvalBranchQuota(200_000);
        var bitmap: [260]u8 = undefined;
        for (&bitmap, 0..) |*value, i| value.* = @truncate(i * 73 + 19);
        for ([_]usize{ 0, 1, 7, 8, 9, 15, 16, 17, 127, 128, 129, 255, 256, 257 }) |len| {
            const bytes = bitmap[0 .. len + 2];
            try std.testing.expectEqual(reference(bytes, 0, bytes.len * 8), try population(bytes));
        }
        for (0..8) |offset| {
            try checkWindow(&bitmap, offset, 1);
            try checkWindow(&bitmap, offset, 16 - offset);
            try checkWindow(&bitmap, offset, 2064 + offset);
        }
        @memset(&bitmap, 0);
        try std.testing.expectEqual(@as(usize, 0), try population(&bitmap));
        bitmap[bitmap.len - 2] = 0x81;
        try std.testing.expectEqual(@as(usize, 2), try population(&bitmap));
        try std.testing.expectError(error.BitmapOutOfBounds, Window.checked(&bitmap, std.math.maxInt(usize), 2));
    }
}
