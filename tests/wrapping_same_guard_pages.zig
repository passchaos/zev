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

fn widenAccTypes(comptime T: type) []const type {
    return switch (T) {
        u8 => &.{ u16, i16, u32, i32, u64, i64 },
        i8 => &.{ i16, i32, i64 },
        u16 => &.{ u32, i32, u64, i64 },
        i16 => &.{ i32, i64 },
        u32 => &.{ u64, i64 },
        i32 => &.{i64},
        else => unreachable,
    };
}

inline fn extendToU64(comptime T: type, v: T) u64 {
    return if (@typeInfo(T).int.signedness == .signed)
        @bitCast(@as(i64, v))
    else
        v;
}

inline fn truncateToAcc(comptime Acc: type, sum64: u64) Acc {
    const UAcc = @Int(.unsigned, @bitSizeOf(Acc));
    return @bitCast(@as(UAcc, @truncate(sum64)));
}

fn expectWidenAllAccs(comptime T: type, src: []const T, expected_u64: u64) !void {
    std.mem.doNotOptimizeAway(src.ptr);
    inline for (comptime widenAccTypes(T)) |Acc| {
        const expected = truncateToAcc(Acc, expected_u64);
        try std.testing.expectEqual(expected, z.sumOrderedAs(T, Acc, src, .wrapping));
        try std.testing.expectEqual(expected, z.sumTreeAs(T, Acc, src, .wrapping));
    }
}

fn checkProtectedWidening(comptime T: type) !void {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const max_len: usize = 4097;
    const live_bytes = std.mem.alignForward(usize, (max_len + 32) * @sizeOf(T), page);
    const mapping = try std.posix.mmap(null, live_bytes + 2 * page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const middle = mapping[page..][0..live_bytes];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(middle.ptr)), live_bytes, .{ .READ = true, .WRITE = true }));
    const live: []T = @ptrCast(@alignCast(middle));

    const prefix = try std.testing.allocator.alloc(u64, live.len + 1);
    defer std.testing.allocator.free(prefix);
    prefix[0] = 0;

    const U = @Int(.unsigned, @bitSizeOf(T));
    for (live, 0..) |*slot, i| {
        const val: T = @bitCast(@as(U, @truncate((@as(u64, @intCast(i)) *% 0x9e3779b97f4a7c15) ^ 0xd1b54a32d192ed03)));
        slot.* = val;
        prefix[i + 1] = prefix[i] +% extendToU64(T, val);
    }

    const leading_unreadable: []const T = @ptrCast(@alignCast(mapping[0..0]));
    const trailing_unreadable: []const T = @ptrCast(@alignCast(mapping[page + live_bytes ..][0..0]));
    try expectWidenAllAccs(T, leading_unreadable, 0);
    try expectWidenAllAccs(T, trailing_unreadable, 0);

    const max_align_elems = 32 / @sizeOf(T);
    const extra_lengths = [_]usize{ 2047, 2048, 2049, 4095, 4096, 4097 };

    // Every length 0..1025 right against leading and trailing PROT_NONE guard pages.
    for (0..1026) |len| {
        try expectWidenAllAccs(T, live[0..len], prefix[len] -% prefix[0]);
        const tail_start = live.len - len;
        try expectWidenAllAccs(T, live[tail_start..], prefix[live.len] -% prefix[tail_start]);
        if (len <= 257) {
            for (1..max_align_elems) |off| {
                try expectWidenAllAccs(T, live[off..][0..len], prefix[off + len] -% prefix[off]);
            }
        }
    }
    for (extra_lengths) |len| {
        for (0..max_align_elems) |off| {
            try expectWidenAllAccs(T, live[off..][0..len], prefix[off + len] -% prefix[off]);
        }
        const tail_start = live.len - len;
        try expectWidenAllAccs(T, live[tail_start..], prefix[live.len] -% prefix[tail_start]);
    }

    // Single-lane sweep right against both leading and trailing PROT_NONE guard pages.
    for ([_]usize{ 1, 2, 3, 4, 7, 8, 15, 16, 17, 31, 32, 33, 63, 64, 65, 128, 256, 512, 513, 1024, 1025 }) |len| {
        for ([_][]T{ live[0..len], live[live.len - len ..] }) |slice| {
            @memset(slice, 0);
            for ([_]T{ std.math.maxInt(T), std.math.minInt(T) }) |probe| {
                if (probe == 0) continue;
                const expected_u64 = extendToU64(T, probe);
                const indices = [_]usize{ 0, 1, len / 2, len - 1 };
                for (indices) |idx| {
                    if (idx >= len) continue;
                    slice[idx] = probe;
                    try expectWidenAllAccs(T, slice, expected_u64);
                    slice[idx] = 0;
                }
            }
        }
    }
}

test "same-width wrapping sums respect leading and trailing PROT_NONE guard pages for all 8 integer types" {
    inline for (all_int_types) |T| {
        try checkProtectedSameWidth(T);
    }
}

test "widening wrapping sums respect leading and trailing PROT_NONE guard pages for all 18 valid pairs" {
    inline for (.{ u8, i8, u16, i16, u32, i32 }) |T| {
        try checkProtectedWidening(T);
    }
}
