const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

fn starts(comptime D: type, x: D.V) D.Mask {
    return D.ne(x & D.splat(0xc0), D.splat(0x80));
}
fn identity(comptime D: type, x: D.V) D.V {
    return x;
}

test "SIMD tails never read or write a neighboring protected page" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const input_mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(input_mapping);
    const output_mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(output_mapping);
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(input_mapping.ptr + page)), page, .{ .READ = true, .WRITE = true }));
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(output_mapping.ptr + page)), page, .{ .READ = true, .WRITE = true }));
    const input = input_mapping[page..][0..page];
    const output = output_mapping[page..][0..page];
    @memset(input, 0x81);
    for (0..130) |len| {
        const src = input[page - len ..];
        const dst = output[page - len ..];
        @memset(output, 99);
        try std.testing.expectEqual(@as(usize, 0), z.countIf(u8, src, starts));
        try std.testing.expect(z.findFirst(u8, src, starts) == null);
        try z.map(u8, src, dst, identity);
        try std.testing.expectEqualSlices(u8, src, dst);
        try std.testing.expectEqual(@as(u8, 99), output[page - len - 1]);
        inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |n| {
            const D = z.Block(u8, .{ .fixed = n });
            @memset(output, 99);
            var it = D.chunks(len);
            while (it.full()) |c| c.store(dst, c.load(src));
            if (it.tail()) |t| {
                const value = t.loadOr(src, 0);
                try std.testing.expectEqual(@as(usize, 0), starts(D, value).andWith(t.active()).count());
                t.store(dst, value);
            }
            try std.testing.expectEqualSlices(u8, src, dst);
            try std.testing.expectEqual(@as(u8, 99), output[page - len - 1]);
        }
    }
    // A zero-length slice may point directly into an inaccessible page.
    try std.testing.expectEqual(@as(usize, 0), z.countIf(u8, input_mapping[0..0], starts));
    try z.map(u8, input_mapping[0..0], output_mapping[0..0], identity);
    const D = z.Block(u8, .{ .fixed = 4 });
    const invalid: D.Indices = @splat(std.math.maxInt(usize));
    const gathered: [4]u8 = D.gather(input_mapping[0..0], invalid, D.Mask.splat(false), 7);
    try std.testing.expectEqualSlices(u8, &.{ 7, 7, 7, 7 }, &gathered);
    D.scatter(output_mapping[0..0], invalid, D.Mask.splat(false), D.splat(1));
    try std.testing.expectEqual(@as(usize, 0), D.compressStore(output_mapping[0..0], D.Mask.splat(false), D.splat(1)));
}
