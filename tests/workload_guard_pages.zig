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

test "Vort IEEE and Castagnoli CRC kernels never cross protected pages at either edge" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const plan = try w.resolve(std.testing.io, .{ .pick = .available });
    const page = std.heap.pageSize();
    const usable_pages: usize = 4;
    const mapping = try std.posix.mmap(null, page * (usable_pages + 2), .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(mapping.ptr + page)), page * usable_pages, .{ .READ = true, .WRITE = true }));
    const input = mapping[page..][0 .. page * usable_pages];
    for (input, 0..) |*byte, index| byte.* = @truncate(index *% 73 +% 11);

    const checkSlice = struct {
        fn run(active: w.Plan, bytes: []const u8) !void {
            const exp_ieee = std.hash.crc.Crc32IsoHdlc.hash(bytes);
            const exp_cast = std.hash.crc.Crc32Iscsi.hash(bytes);
            try std.testing.expectEqual(exp_ieee, active.ieee(0, bytes));
            try std.testing.expectEqual(exp_cast, active.castagnoli(0, bytes));
        }
    }.run;

    for (0..516) |len| {
        try checkSlice(plan, input[0..len]);
        try checkSlice(plan, input[input.len - len ..]);
    }
    for ([_]usize{ 767, 768, 769, 3071, 3072, 3073, 4088, 4096, 9215, 9216, 9217, input.len }) |len| {
        try checkSlice(plan, input[0..len]);
        try checkSlice(plan, input[input.len - len ..]);
    }
    inline for (.{ w.Profile.x86_vpclmul, w.Profile.x86_pclmul, w.Profile.x86_sse42, w.Profile.arm_pmull, w.Profile.arm_crc32 }) |profile| {
        if (w.resolve(std.testing.io, .{ .require = .{ .castagnoli = profile } })) |forced| {
            for ([_]usize{ 0, 1, 4, 15, 16, 95, 96, 97, 127, 128, 129, 143, 191, 192, 193, 767, 768, 769, 3071, 3072, 3073, 4088, 9216 }) |len| {
                try std.testing.expectEqual(std.hash.crc.Crc32Iscsi.hash(input[0..len]), forced.castagnoli(0, input[0..len]));
                try std.testing.expectEqual(std.hash.crc.Crc32Iscsi.hash(input[input.len - len ..]), forced.castagnoli(0, input[input.len - len ..]));
            }
        } else |_| {}
    }
}
