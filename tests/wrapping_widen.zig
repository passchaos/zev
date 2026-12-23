const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

fn check(comptime T: type, comptime Acc: type, src: []const T) !void {
    const ptr: [*]const volatile T = src.ptr;
    var wide: u128 = 0;
    for (0..src.len) |i| wide += ptr[i];
    const expected: Acc = @truncate(wide);
    std.mem.doNotOptimizeAway(src.ptr);
    try std.testing.expectEqual(expected, z.sumOrderedAs(T, Acc, src, .wrapping));
    try std.testing.expectEqual(expected, z.sumTreeAs(T, Acc, src, .wrapping));
}

const long_lengths = [_]usize{ 255, 256, 257, 511, 512, 513, 1023, 1024, 1025, 4095, 4096, 4097, 65535, 65536, 65537, 65538, 65539 };

test "widen wrapping patterns lengths and every element alignment" {
    inline for (.{ u8, u16 }) |T| {
        const storage = try std.testing.allocator.alignedAlloc(T, .@"64", 65539 + 64 / @sizeOf(T));
        defer std.testing.allocator.free(storage);
        for (0..5) |pattern| {
            for (storage, 0..) |*v, i| v.* = switch (pattern) {
                0 => 0,
                1 => std.math.maxInt(T),
                2 => if (i % 2 == 0) std.math.maxInt(T) else 1,
                3 => @as(T, 1) << (@bitSizeOf(T) - 1),
                else => @truncate((@as(u64, @intCast(i)) *% 0x9e3779b97f4a7c15) ^ 0xd1b54a32d192ed03),
            };
            for (0..64 / @sizeOf(T)) |offset| {
                inline for (.{ u32, u64 }) |Acc| {
                    for (0..258) |n| try check(T, Acc, storage[offset..][0..n]);
                    // Longer cases need only the first eight element alignments.
                    if (offset < 8) for (long_lengths) |n| try check(T, Acc, storage[offset..][0..n]);
                }
            }
        }
    }
}

test "widen wrapping keeps every short lane exactly once" {
    var storage: [130]u16 = undefined;
    for (0..131) |n| {
        @memset(&storage, 0);
        for (0..n) |i| {
            storage[i] = 65535;
            inline for (.{ u32, u64 }) |Acc| try check(u16, Acc, storage[0..n]);
            storage[i] = 0;
        }
    }
}

test "widen wrapping global reduction and individual accumulator overflow" {
    // At 65537 all-max u16 values the u32 total is exactly maxInt(u32).
    // At 65538 it first wraps. The larger case also wraps an individual SIMD
    // lane, not merely the final horizontal reduction or merged accumulators.
    const n = 4 * z.Block(u32, .native).N * 65538 + 3;
    const storage = try std.testing.allocator.alloc(u16, n);
    defer std.testing.allocator.free(storage);
    @memset(storage, 65535);
    for ([_]usize{ 65536, 65537, 65538, n - 3, n - 2, n - 1, n }) |len| {
        try check(u16, u32, storage[0..len]);
        try check(u16, u64, storage[0..len]);
    }
    try std.testing.expectEqual(@as(u32, 0xffffffff), z.sumOrderedAs(u16, u32, storage[0..65537], .checked));
    try std.testing.expectEqual(@as(u32, 0xffffffff), z.sumTreeAs(u16, u32, storage[0..65537], .checked));
    try std.testing.expectEqual(@as(u32, 0xffffffff), z.sumOrderedAs(u16, u32, storage[0..65538], .saturating));
    try std.testing.expectEqual(@as(u32, 0xffffffff), z.sumTreeAs(u16, u32, storage[0..65538], .saturating));
}

test "widen wrapping exact protected-page reads including wrap threshold" {
    if (comptime builtin.os.tag != .linux) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const live_bytes = std.mem.alignForward(usize, 65539 * 2, page);
    const mapping = try std.posix.mmap(null, live_bytes + 2 * page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const middle = mapping[page..][0..live_bytes];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(middle.ptr)), live_bytes, .{ .READ = true, .WRITE = true }));
    inline for (.{ u8, u16 }) |T| {
        const live: []T = @alignCast(std.mem.bytesAsSlice(T, middle));
        @memset(live, std.math.maxInt(T));
        inline for (.{ u32, u64 }) |Acc| {
            // Empty slices can point inside a completely inaccessible page.
            try check(T, Acc, @alignCast(std.mem.bytesAsSlice(T, mapping[0..0])));
            for (0..258 + long_lengths.len) |index| {
                const n = if (index < 258) index else long_lengths[index - 258];
                try check(T, Acc, live[0..n]);
                try check(T, Acc, live[live.len - n ..]);
            }
        }
    }
}

test "widen wrapping comptime and excluded conversions unchanged" {
    inline for (.{ u8, u16 }) |T| inline for (.{ u32, u64 }) |Acc| {
        const values = [_]T{ std.math.maxInt(T), 1, 17, 0 };
        const expected: Acc = @as(Acc, std.math.maxInt(T)) + 18;
        try std.testing.expectEqual(expected, comptime z.sumOrderedAs(T, Acc, &values, .wrapping));
        try std.testing.expectEqual(expected, comptime z.sumTreeAs(T, Acc, &values, .wrapping));
    };
    try std.testing.expectEqual(@as(i32, -65537), z.sumOrderedAs(i16, i32, &.{ -32768, -32768, -1 }, .wrapping));
    try std.testing.expectEqual(@as(u8, 44), z.sumOrderedAs(u16, u8, &.{ 200, 100 }, .wrapping));
    try std.testing.expectEqual(@as(i8, -16), z.sumTreeAs(u16, i8, &.{ 120, 120 }, .wrapping));
}
