const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

const all_int_types = .{ u8, i8, u16, i16, u32, i32, u64, i64 };

fn scalarWrappingSum(comptime T: type, src: []const T) T {
    var acc: T = 0;
    for (src) |v| acc +%= v;
    return acc;
}

fn expectBoth(comptime T: type, src: []const T) !void {
    const expected = scalarWrappingSum(T, src);
    std.mem.doNotOptimizeAway(src.ptr);
    try std.testing.expectEqual(expected, z.sumOrderedAs(T, T, src, .wrapping));
    try std.testing.expectEqual(expected, z.sumTreeAs(T, T, src, .wrapping));
}

fn checkProtectedSameWidth(comptime T: type) !void {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const max_len: usize = 4097;
    const live_bytes = std.mem.alignForward(usize, (max_len + 32) * @sizeOf(T), page);
    // Reserve inaccessible PROT_NONE leading and trailing guard pages; enable RW only in the middle.
    const mapping = try std.posix.mmap(null, live_bytes + 2 * page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const middle = mapping[page..][0..live_bytes];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(middle.ptr)), live_bytes, .{ .READ = true, .WRITE = true }));
    const live: []T = @ptrCast(@alignCast(middle));

    const U = @Int(.unsigned, @bitSizeOf(T));
    for (live, 0..) |*slot, i| {
        slot.* = @bitCast(@as(U, @truncate((@as(u64, @intCast(i)) *% 0x9e3779b97f4a7c15) ^ 0xd1b54a32d192ed03)));
    }

    // Empty slices pointing directly into PROT_NONE pages must never dereference.
    const leading_unreadable: []const T = @ptrCast(@alignCast(mapping[0..0]));
    const trailing_unreadable: []const T = @ptrCast(@alignCast(mapping[page + live_bytes ..][0..0]));
    try expectBoth(T, leading_unreadable);
    try expectBoth(T, trailing_unreadable);

    // Every length 0..640 plus bulk power boundaries tested against BOTH guard edges
    // and every 32B/16B misalignment residue (0..31 / elem_size).
    const max_align_elems = 32 / @sizeOf(T);
    const extra_lengths = [_]usize{ 767, 768, 769, 1023, 1024, 1025, 2047, 2048, 2049, 4095, 4096, 4097 };

    for (0..641) |len| {
        // Leading guard abutment + all sub-32B alignments starting near page start.
        for (0..max_align_elems) |off| {
            try expectBoth(T, live[off..][0..len]);
        }
        // Trailing guard abutment: exact end of live region (zero bytes of padding after src).
        try expectBoth(T, live[live.len - len ..]);
    }
    for (extra_lengths) |len| {
        for (0..max_align_elems) |off| {
            try expectBoth(T, live[off..][0..len]);
        }
        try expectBoth(T, live[live.len - len ..]);
    }

    // Single-lane sweep right against both leading and trailing PROT_NONE guard pages.
    for ([_]usize{ 1, 7, 8, 15, 16, 17, 31, 32, 33, 64, 65, 128, 256, 512, 513 }) |len| {
        for ([_][]T{ live[0..len], live[live.len - len ..] }) |slice| {
            @memset(slice, 0);
            const probe: T = std.math.maxInt(T);
            const indices = [_]usize{ 0, 1, len / 2, len - 1 };
            for (indices) |idx| {
                if (idx >= len) continue;
                slice[idx] = probe;
                try expectBoth(T, slice);
                slice[idx] = 0;
            }
        }
    }
}

test "same-width wrapping sums respect leading and trailing PROT_NONE guard pages for all 8 integer types" {
    inline for (all_int_types) |T| {
        try checkProtectedSameWidth(T);
    }
}
