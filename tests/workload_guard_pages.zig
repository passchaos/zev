const std = @import("std");
const builtin = @import("builtin");
const w = @import("workloads");

test "real starts counter never crosses a protected page at any tail length" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const plan = try w.resolve(std.testing.io, .{ .pick = .available });
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(mapping.ptr + page)), page, .{ .READ = true, .WRITE = true }));
    const input = mapping[page..][0..page];
    for (0..3) |pattern| {
        for (input, 0..) |*byte, index| byte.* = if (pattern == 0) 0x80 else if (pattern == 1) 0xff else @truncate(index * 73 + 11);
        for (0..130) |len| {
            const bytes = input[page - len ..];
            var expected: usize = 0;
            for (bytes) |byte| expected += @intFromBool(byte & 0xc0 != 0x80);
            try std.testing.expectEqual(expected, plan.countStarts(bytes));
            try std.testing.expectEqual(expected, w.direct.countStarts(bytes));
        }
    }
    try std.testing.expectEqual(@as(usize, 0), plan.countStarts(mapping[0..0]));
    try std.testing.expectEqual(@as(usize, 0), w.direct.countStarts(mapping[0..0]));
}
