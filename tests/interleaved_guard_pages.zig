const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

noinline fn verifyInterleavedGuardMatrix(
    comptime T: type,
    comptime vec_bytes: usize,
    comptime channels: usize,
    live_in: []u8,
    live_out: []u8,
) !void {
    @setEvalBranchQuota(200_000);
    const D = z.Block(T, .{ .fixed = vec_bytes / @sizeOf(T) });
    const Bits = @Int(.unsigned, @bitSizeOf(T));
    const page = live_in.len;
    const block_elems = D.N * channels;
    const block_bytes = block_elems * @sizeOf(T);

    // Full block flush against leading PROT_NONE, trailing PROT_NONE, and shifted by 1 element.
    const placements = [_]usize{
        0,
        @sizeOf(T),
        page - block_bytes,
        page - block_bytes - @sizeOf(T),
    };
    for (placements) |start_byte| {
        const src: []T = @ptrCast(@alignCast(live_in[start_byte..][0..block_bytes]));
        const dst: []T = @ptrCast(@alignCast(live_out[start_byte..][0..block_bytes]));
        for (src, 0..) |*slot, i| {
            const raw: Bits = @truncate((@as(u64, i) *% 0x9e37_79b9_7f4a_7c15) ^ 0xd1b5_4a32_d192_ed03);
            slot.* = @bitCast(raw);
        }
        @memset(live_out, 0xee);
        std.mem.doNotOptimizeAway(src.ptr);
        const planes = D.loadInterleaved(channels, src);
        inline for (0..channels) |c| {
            const plane: [D.N]T = planes[c];
            for (0..D.N) |lane| {
                try std.testing.expectEqual(
                    @as(Bits, @bitCast(src[lane * channels + c])),
                    @as(Bits, @bitCast(plane[lane])),
                );
            }
        }
        D.storeInterleaved(channels, dst, planes);
        for (dst, src) |got, exp| {
            try std.testing.expectEqual(@as(Bits, @bitCast(exp)), @as(Bits, @bitCast(got)));
        }
        if (start_byte > 0) try std.testing.expectEqual(@as(u8, 0xee), live_out[start_byte - 1]);
        if (start_byte + block_bytes < page) try std.testing.expectEqual(@as(u8, 0xee), live_out[start_byte + block_bytes]);
    }

    // Streaming chunks + tail flush against trailing PROT_NONE guard page.
    const frame_counts = [_]usize{ 1, D.N - 1, D.N, D.N + 1, 2 * D.N + 1 };
    for (frame_counts) |frames| {
        const bytes = frames * channels * @sizeOf(T);
        if (bytes > page) continue;
        const start_byte = page - bytes;
        const src: []T = @ptrCast(@alignCast(live_in[start_byte..][0..bytes]));
        const dst: []T = @ptrCast(@alignCast(live_out[start_byte..][0..bytes]));
        for (src, 0..) |*slot, i| {
            const raw: Bits = @truncate((@as(u64, i) *% 0x517c_c1b7_2722_0a95) ^ 0x1234_5678_9abc_def0);
            slot.* = @bitCast(raw);
        }
        @memset(live_out, 0xdd);
        std.mem.doNotOptimizeAway(src.ptr);
        var it = D.chunks(frames);
        while (it.full()) |blk| {
            const planes = blk.loadInterleaved(channels, src);
            blk.storeInterleaved(channels, dst, planes);
        }
        if (it.tail()) |tail| {
            var fill: [channels]T = undefined;
            inline for (0..channels) |c| fill[c] = @bitCast(@as(Bits, @truncate(0x7000 + c)));
            const planes = tail.loadInterleavedOr(channels, src, fill);
            tail.storeInterleaved(channels, dst, planes);
        }
        for (dst, src) |got, exp| {
            try std.testing.expectEqual(@as(Bits, @bitCast(exp)), @as(Bits, @bitCast(got)));
        }
        if (start_byte > 0) try std.testing.expectEqual(@as(u8, 0xdd), live_out[start_byte - 1]);
    }
}

test "interleaved load/store across all 10 types, 4 channels and 16/32/64B widths respect PROT_NONE guard pages" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const in_map = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(in_map);
    const out_map = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(out_map);
    const live_in = in_map[page..][0..page];
    const live_out = out_map[page..][0..page];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(live_in.ptr)), page, .{ .READ = true, .WRITE = true }));
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(live_out.ptr)), page, .{ .READ = true, .WRITE = true }));

    inline for (.{ u8, i8, u16, i16, u32, i32, f32, u64, i64, f64 }) |T| {
        inline for (.{ 16, 32, 64 }) |vec_bytes| {
            inline for (.{ 2, 3, 4, 8 }) |channels| {
                try verifyInterleavedGuardMatrix(T, vec_bytes, channels, live_in, live_out);
            }
        }
    }
}
