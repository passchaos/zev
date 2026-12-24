const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

fn findNonzeroGreaterThan90(comptime D: type, value: D.V) D.Mask {
    if (D.eq(value, D.splat(0)).any()) @panic("findFirst predicate received a zero element");
    return D.gt(value, D.splat(90));
}

fn findEq97(comptime D: type, value: D.V) D.Mask {
    return D.eq(value, D.splat(97));
}

test "findFirst never reads past leading or trailing PROT_NONE guard pages across all types and lengths" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const live_bytes = page * 2;
    const mapping = try std.posix.mmap(null, live_bytes + page * 2, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const middle = mapping[page..][0..live_bytes];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(middle.ptr)), live_bytes, .{ .READ = true, .WRITE = true }));

    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64, f32, f64 }) |T| {
        const live: []T = @ptrCast(@alignCast(middle));
        const hit: T = 97;
        const miss: T = 17;

        // Empty slice whose pointer sits directly on a PROT_NONE page must perform zero reads.
        const empty_unreadable: []const T = @as([*]const T, @ptrCast(@alignCast(mapping.ptr)))[0..0];
        try std.testing.expectEqual(@as(?usize, null), z.findFirst(T, empty_unreadable, findNonzeroGreaterThan90));

        const max_len: usize = @min(live.len, 520);
        for (0..max_len) |len| {
            const edges = [_][]T{ live[0..len], live[live.len - len ..] };
            for (edges) |src| {
                @memset(src, miss);
                std.mem.doNotOptimizeAway(src.ptr);
                // Full miss scans the entire slice right up to both guard-page edges.
                try std.testing.expectEqual(@as(?usize, null), z.findFirst(T, src, findNonzeroGreaterThan90));
                try std.testing.expectEqual(@as(?usize, null), z.findFirst(T, src, findEq97));

                if (len == 0) continue;

                // Leading edge hit, middle hit, and trailing edge hit.
                const key_positions = [_]usize{ 0, len / 2, len - 1 };
                for (key_positions) |pos| {
                    src[pos] = hit;
                    std.mem.doNotOptimizeAway(src.ptr);
                    try std.testing.expectEqual(@as(?usize, pos), z.findFirst(T, src, findNonzeroGreaterThan90));
                    try std.testing.expectEqual(@as(?usize, pos), z.findFirst(T, src, findEq97));
                    src[pos] = miss;
                }

                // Exhaustive single-hit scan for every position on short and medium lengths.
                if (len <= 130) {
                    for (0..len) |pos| {
                        src[pos] = hit;
                        try std.testing.expectEqual(@as(?usize, pos), z.findFirst(T, src, findNonzeroGreaterThan90));
                        src[pos] = miss;
                    }
                }
            }
        }

        // Larger lengths crossing multiple cache lines and page boundaries.
        const large_lens = [_]usize{
            @min(live.len, 1023),
            @min(live.len, 1024),
            @min(live.len, 1025),
            live.len - 1,
            live.len,
        };
        for (large_lens) |len| {
            const edges = [_][]T{ live[0..len], live[live.len - len ..] };
            for (edges) |src| {
                @memset(src, miss);
                try std.testing.expectEqual(@as(?usize, null), z.findFirst(T, src, findNonzeroGreaterThan90));
                src[len - 1] = hit;
                try std.testing.expectEqual(@as(?usize, len - 1), z.findFirst(T, src, findNonzeroGreaterThan90));
                src[0] = hit;
                try std.testing.expectEqual(@as(?usize, 0), z.findFirst(T, src, findNonzeroGreaterThan90));
                src[0] = miss;
                src[len - 1] = miss;
            }
        }
    }
}
