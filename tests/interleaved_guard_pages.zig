const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

fn Runtime(comptime T: type, comptime N: usize, comptime channels: usize) type {
    const D = z.Block(T, .{ .fixed = N });
    return struct {
        noinline fn loadFull(src: []const T) [channels]D.V {
            return D.loadInterleaved(channels, src);
        }
        noinline fn storeFull(dst: []T, values: [channels]D.V) void {
            D.storeInterleaved(channels, dst, values);
        }
        noinline fn loadTailOr(src: []const T, frames: usize, fill: [channels]T) [channels]D.V {
            const tail: D.Tail = .{ .offset = 0, .len = frames };
            return tail.loadInterleavedOr(channels, src, fill);
        }
        noinline fn storeTail(dst: []T, frames: usize, values: [channels]D.V) void {
            const tail: D.Tail = .{ .offset = 0, .len = frames };
            tail.storeInterleaved(channels, dst, values);
        }
        noinline fn streamCopy(src: []const T, dst: []T, frames: usize, fill: [channels]T) void {
            var it = D.chunks(frames);
            while (it.full()) |blk| {
                const planes = blk.loadInterleaved(channels, src);
                blk.storeInterleaved(channels, dst, planes);
            }
            if (it.tail()) |tail| {
                const planes = tail.loadInterleavedOr(channels, src, fill);
                tail.storeInterleaved(channels, dst, planes);
            }
        }
    };
}

noinline fn verifyInterleavedGuardMatrix(
    comptime T: type,
    comptime vec_bytes: usize,
    comptime channels: usize,
    live_in: []u8,
    live_out: []u8,
    rw_ro: []u8,
) !void {
    @setEvalBranchQuota(200_000);
    const N = vec_bytes / @sizeOf(T);
    const D = z.Block(T, .{ .fixed = N });
    const R = Runtime(T, N, channels);
    const Bits = @Int(.unsigned, @bitSizeOf(T));
    const page = live_in.len;
    const block_elems = D.N * channels;
    const block_bytes = block_elems * @sizeOf(T);

    // 1. Full block flush against leading PROT_NONE, trailing PROT_NONE, and shifted by 1 element.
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
        const clear_lo = start_byte -| 16;
        const clear_hi = @min(page, start_byte + block_bytes + 16);
        @memset(live_out[clear_lo..clear_hi], 0xee);
        const planes = R.loadFull(src);
        inline for (0..channels) |c| {
            const plane: [D.N]T = planes[c];
            for (0..D.N) |lane| {
                try std.testing.expectEqual(
                    @as(Bits, @bitCast(src[lane * channels + c])),
                    @as(Bits, @bitCast(plane[lane])),
                );
            }
        }
        R.storeFull(dst, planes);
        for (dst, src) |got, exp| {
            try std.testing.expectEqual(@as(Bits, @bitCast(exp)), @as(Bits, @bitCast(got)));
        }
        if (start_byte > 0) try std.testing.expectEqual(@as(u8, 0xee), live_out[start_byte - 1]);
        if (start_byte + block_bytes < page) try std.testing.expectEqual(@as(u8, 0xee), live_out[start_byte + block_bytes]);
    }

    // 2. Direct Tail.loadInterleavedOr & Tail.storeInterleaved across ALL frames = 1..D.N-1
    //    at leading PROT_NONE, trailing PROT_NONE, shifted by 1 element, AND roomy PROT_READ suffix.
    var fill: [channels]T = undefined;
    var fill_bits: [channels]Bits = undefined;
    inline for (0..channels) |c| {
        fill_bits[c] = if (T == f32)
            0x7fc0_1000 | @as(u32, c)
        else if (T == f64)
            0x7ff8_0000_0000_1000 | @as(u64, c)
        else
            @truncate(0x7000_0000_0000_0000 +% c * 0x1111);
        fill[c] = @bitCast(fill_bits[c]);
    }

    const ro_sentinel: Bits = @truncate(@as(u64, 0xa6a6_a6a6_a6a6_a6a6));
    const rw_ro_words: []Bits = @ptrCast(@alignCast(rw_ro));
    const boundary = page / @sizeOf(T);

    var max_frames: usize = D.N;
    std.mem.doNotOptimizeAway(&max_frames);
    for (1..max_frames) |frames| {
        const elems = frames * channels;
        const bytes = elems * @sizeOf(T);
        const tail_starts = [_]usize{
            0,
            @sizeOf(T),
            page - bytes,
            page - bytes - @sizeOf(T),
        };
        for (tail_starts) |start_byte| {
            const src: []T = @ptrCast(@alignCast(live_in[start_byte..][0..bytes]));
            const dst: []T = @ptrCast(@alignCast(live_out[start_byte..][0..bytes]));
            for (src, 0..) |*slot, i| {
                const raw: Bits = @truncate((@as(u64, i + frames) *% 0x517c_c1b7_2722_0a95) ^ 0x1234_5678_9abc_def0);
                slot.* = @bitCast(raw);
            }
            const clear_lo = start_byte -| 16;
            const clear_hi = @min(page, start_byte + bytes + 16);
            @memset(live_out[clear_lo..clear_hi], 0xdd);
            const planes = R.loadTailOr(src, frames, fill);
            inline for (0..channels) |c| {
                const plane: [D.N]T = planes[c];
                for (0..D.N) |lane| {
                    const exp_bits = if (lane < frames) @as(Bits, @bitCast(src[lane * channels + c])) else fill_bits[c];
                    try std.testing.expectEqual(exp_bits, @as(Bits, @bitCast(plane[lane])));
                }
            }
            R.storeTail(dst, frames, planes);
            for (dst, src) |got, exp| {
                try std.testing.expectEqual(@as(Bits, @bitCast(exp)), @as(Bits, @bitCast(got)));
            }
            for (clear_lo..start_byte) |b| try std.testing.expectEqual(@as(u8, 0xdd), live_out[b]);
            for (start_byte + bytes..clear_hi) |b| try std.testing.expectEqual(@as(u8, 0xdd), live_out[b]);
        }

        // Roomy PROT_READ suffix: Tail.storeInterleaved ending right at the RW | RO boundary,
        // with the destination slice extending into the read-only page.
        const ro_start = boundary - elems;
        @memset(rw_ro_words[ro_start - channels .. boundary], ro_sentinel);
        const roomy_dst: []T = @ptrCast(rw_ro_words[ro_start..][0 .. (D.N + 2) * channels]);
        const src_tail: []T = @ptrCast(@alignCast(live_in[page - bytes ..][0..bytes]));
        const planes = R.loadTailOr(src_tail, frames, fill);
        R.storeTail(roomy_dst, frames, planes);
        for (ro_start - channels..ro_start) |i| try std.testing.expectEqual(ro_sentinel, rw_ro_words[i]);
        for (0..elems) |i| try std.testing.expectEqual(@as(Bits, @bitCast(src_tail[i])), rw_ro_words[ro_start + i]);
        for (boundary..boundary + channels) |i| try std.testing.expectEqual(ro_sentinel, rw_ro_words[i]);
    }

    // 3. Streaming chunks + tail flush against trailing PROT_NONE guard page.
    const frame_counts = [_]usize{ 1, D.N - 1, D.N, D.N + 1, 2 * D.N - 1, 2 * D.N + 1 };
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
        @memset(live_out[start_byte -| 16..page], 0xdd);
        R.streamCopy(src, dst, frames, fill);
        for (dst, src) |got, exp| {
            try std.testing.expectEqual(@as(Bits, @bitCast(exp)), @as(Bits, @bitCast(got)));
        }
        if (start_byte > 0) try std.testing.expectEqual(@as(u8, 0xdd), live_out[start_byte - 1]);
    }
}

test "interleaved load/store across all 10 types, 4 channels and 8/16/32/64B widths respect PROT_NONE and PROT_READ guard pages" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const in_map = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(in_map);
    const out_map = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(out_map);
    const rw_ro_map = try std.posix.mmap(null, page * 4, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(rw_ro_map);

    const live_in = in_map[page..][0..page];
    const live_out = out_map[page..][0..page];
    const rw_ro = rw_ro_map[page..][0 .. 2 * page];
    if (std.posix.system.mprotect(@ptrCast(@alignCast(live_in.ptr)), page, .{ .READ = true, .WRITE = true }) != 0 or
        std.posix.system.mprotect(@ptrCast(@alignCast(live_out.ptr)), page, .{ .READ = true, .WRITE = true }) != 0 or
        std.posix.system.mprotect(@ptrCast(@alignCast(rw_ro.ptr)), 2 * page, .{ .READ = true, .WRITE = true }) != 0)
        return error.ProtectFailed;
    @memset(rw_ro, 0xa6);
    if (std.posix.system.mprotect(@ptrCast(@alignCast(rw_ro[page..].ptr)), page, .{ .READ = true }) != 0)
        return error.ProtectFailed;

    inline for (.{ u8, i8, u16, i16, u32, i32, f32, u64, i64, f64 }) |T| {
        inline for (.{ 16, 32, 64 }) |vec_bytes| {
            inline for (.{ 2, 3, 4, 8 }) |channels| {
                try verifyInterleavedGuardMatrix(T, vec_bytes, channels, live_in, live_out, rw_ro);
            }
        }
    }
    inline for (.{ u8, i8, u16, i16, u32, f32 }) |T| {
        inline for (.{ 2, 3, 4, 8 }) |channels| {
            try verifyInterleavedGuardMatrix(T, 8, channels, live_in, live_out, rw_ro);
        }
    }
}
