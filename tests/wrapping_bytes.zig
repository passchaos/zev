const std = @import("std");
const z = @import("zev");

fn check(src: []const u8, expected: u64) !void {
    std.mem.doNotOptimizeAway(src.ptr);
    inline for (.{ u32, u64 }) |Acc| {
        try std.testing.expectEqual(@as(Acc, @truncate(expected)), z.sumOrderedAs(u8, Acc, src, .wrapping));
        try std.testing.expectEqual(@as(Acc, @truncate(expected)), z.sumTreeAs(u8, Acc, src, .wrapping));
    }
}

test "byte groups each sparse lane and every offset" {
    var storage: [321]u8 align(64) = @splat(0);
    for (0..64) |offset| {
        for ([_]usize{ 31, 32, 33, 63, 64, 65, 127, 128, 129, 255, 256, 257 }) |n| {
            for (0..n) |lane| {
                storage[offset + lane] = 255;
                try check(storage[offset..][0..n], 255);
                storage[offset + lane] = 0;
            }
        }
    }
}

test "u8 u32 global wrap and long wide vector totals" {
    const width = z.Block(u8, .native).N;
    const global_max = @as(usize, std.math.maxInt(u32)) / 255;
    // Retain the former four-stream u32 stress length as a large-input
    // regression. The new u64 vector lanes do NOT overflow at this length.
    const iterations = @as(usize, std.math.maxInt(u32)) / (255 * width) + 1;
    const lane_wrap = 4 * width * iterations;
    const n = lane_wrap + 3;
    try std.testing.expect(n < 256 * 1024 * 1024);
    const storage = try std.testing.allocator.alloc(u8, n);
    defer std.testing.allocator.free(storage);
    @memset(storage, 255);
    try std.testing.expectEqual(@as(usize, 16843009), global_max);
    const lengths = [_]usize{ global_max - 1, global_max, global_max + 1, global_max + 2, lane_wrap - 4 * width, lane_wrap - 1, lane_wrap, lane_wrap + 1, lane_wrap + 2, n };
    for (lengths) |len| try check(storage[0..len], @as(u64, len) * 255);
    try std.testing.expectEqual(@as(u32, 0xffffffff), z.sumOrderedAs(u8, u32, storage[0..global_max], .checked));
    try std.testing.expectEqual(@as(u32, 0xffffffff), z.sumTreeAs(u8, u32, storage[0..global_max], .checked));
    try std.testing.expectEqual(@as(u32, 0xffffffff), z.sumOrderedAs(u8, u32, storage[0 .. global_max + 1], .saturating));
    try std.testing.expectEqual(@as(u32, 0xffffffff), z.sumTreeAs(u8, u32, storage[0 .. global_max + 1], .saturating));
}

test "byte wrapping comptime full blocks and unchanged exclusions" {
    @setEvalBranchQuota(10000);
    const values = [_]u8{255} ** 257;
    inline for (.{ u32, u64 }) |Acc| {
        try std.testing.expectEqual(@as(Acc, 65535), comptime z.sumOrderedAs(u8, Acc, &values, .wrapping));
        try std.testing.expectEqual(@as(Acc, 65535), comptime z.sumTreeAs(u8, Acc, &values, .wrapping));
        try std.testing.expectEqual(@as(Acc, 65535), z.sumOrderedAs(u8, Acc, &values, .checked));
        try std.testing.expectEqual(@as(Acc, 65535), z.sumTreeAs(u8, Acc, &values, .saturating));
    }
    try std.testing.expectEqual(@as(u16, 65535), z.sumOrderedAs(u8, u16, &values, .wrapping));
    try std.testing.expectEqual(@as(i32, 65535), z.sumTreeAs(u8, i32, &values, .wrapping));
    const floats = [_]f32{ 1.0e20, 1, -1.0e20, 3 };
    try std.testing.expectEqual(@as(f32, 3), z.sumOrdered(f32, &floats));
    try std.testing.expectEqual(@as(f32, 0), z.sumTree(f32, &floats));
}
