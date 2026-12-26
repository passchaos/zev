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

/// Saturating-narrow and 24-bit stores write exactly their declared range, so
/// they may end flush against an unmapped page and may be handed a slice that
/// reaches into a read-only page.
noinline fn verifyFusedGuardMatrix(
    comptime T: type,
    comptime U: type,
    comptime channels: usize,
    comptime vec_bytes: usize,
    live_in: []u8,
    live_out: []u8,
    rw_ro: []u8,
) !void {
    @setEvalBranchQuota(200_000);
    const N = vec_bytes / @sizeOf(T);
    const D = z.Block(T, .{ .fixed = N });
    const page = live_out.len;
    const out_elems = N * channels;
    const out_bytes = out_elems * @sizeOf(U);

    var planes: [channels]D.V = undefined;
    var source: [channels][N]T = undefined;
    inline for (0..channels) |channel| {
        for (&source[channel], 0..) |*sample, lane| {
            // Walks both signs and both saturation bounds in every channel.
            const step: i128 = @as(i128, lane) * 8191 + @as(i128, channel) * 4099;
            sample.* = @intCast(std.math.clamp(@mod(step, 140_000) - 70_000, std.math.minInt(T), std.math.maxInt(T)));
        }
        planes[channel] = source[channel];
    }
    std.mem.doNotOptimizeAway(&planes);

    const starts = [_]usize{ 0, @sizeOf(U), page - out_bytes, page - out_bytes -| @sizeOf(U) };
    for (starts) |start| {
        const dst: []U = @ptrCast(@alignCast(live_out[start..][0..out_bytes]));
        const clear_lo = start -| 16;
        @memset(live_out[clear_lo..@min(page, start + out_bytes + 16)], 0xcc);
        D.storeInterleavedNarrowSat(U, channels, dst, planes);
        for (dst, 0..) |got, i| {
            const sample: i128 = source[i % channels][i / channels];
            const expected: U = @intCast(std.math.clamp(sample, std.math.minInt(U), std.math.maxInt(U)));
            try std.testing.expectEqual(expected, got);
        }
        for (clear_lo..start) |byte| try std.testing.expectEqual(@as(u8, 0xcc), live_out[byte]);
        for (start + out_bytes..@min(page, start + out_bytes + 16)) |byte| try std.testing.expectEqual(@as(u8, 0xcc), live_out[byte]);
    }

    // A destination slice that extends into the read-only suffix must stop after
    // exactly `out_elems` elements.
    const room_offset = page - out_bytes;
    @memset(rw_ro[room_offset - 16 .. room_offset], 0xa6);
    const roomy: []U = @ptrCast(@alignCast(rw_ro[room_offset..][0 .. out_bytes + channels * @sizeOf(U)]));
    D.storeInterleavedNarrowSat(U, channels, roomy, planes);
    for (rw_ro[room_offset - 16 .. room_offset]) |byte| try std.testing.expectEqual(@as(u8, 0xa6), byte);
    for (rw_ro[page..][0 .. channels * @sizeOf(U)]) |byte| try std.testing.expectEqual(@as(u8, 0xa6), byte);
    for (roomy[0..out_elems], 0..) |got, i| {
        const sample: i128 = source[i % channels][i / channels];
        try std.testing.expectEqual(@as(U, @intCast(std.math.clamp(sample, std.math.minInt(U), std.math.maxInt(U)))), got);
    }
    _ = live_in;
}

noinline fn verifyU24GuardMatrix(comptime N: usize, live_out: []u8, rw_ro: []u8) !void {
    const D = z.Block(u32, .{ .fixed = N });
    const page = live_out.len;
    const bytes = 3 * N;
    var words: [N]u32 = undefined;
    for (&words, 0..) |*word, i| word.* = 0xdead_beef ^ (@as(u32, @intCast(i)) *% 0x0101_0101);
    std.mem.doNotOptimizeAway(&words);

    for ([_]usize{ 0, 1, page - bytes, page - bytes - 1 }) |start| {
        const dst = live_out[start..][0..bytes];
        const clear_lo = start -| 16;
        @memset(live_out[clear_lo..@min(page, start + bytes + 16)], 0xbb);
        D.storeU24Le(dst, words);
        for (words, 0..) |word, i| {
            try std.testing.expectEqual(@as(u24, @truncate(word)), std.mem.readInt(u24, dst[3 * i ..][0..3], .little));
        }
        for (clear_lo..start) |byte| try std.testing.expectEqual(@as(u8, 0xbb), live_out[byte]);
        for (start + bytes..@min(page, start + bytes + 16)) |byte| try std.testing.expectEqual(@as(u8, 0xbb), live_out[byte]);
    }

    // Roomy slice crossing into the read-only page.
    @memset(rw_ro[page - bytes - 4 .. page - bytes], 0xa6);
    const roomy = rw_ro[page - bytes ..][0 .. bytes + 4];
    D.storeU24Le(roomy, words);
    for (words, 0..) |word, i| {
        try std.testing.expectEqual(@as(u24, @truncate(word)), std.mem.readInt(u24, roomy[3 * i ..][0..3], .little));
    }
    for (rw_ro[page - bytes - 4 .. page - bytes]) |byte| try std.testing.expectEqual(@as(u8, 0xa6), byte);
    for (rw_ro[page..][0..4]) |byte| try std.testing.expectEqual(@as(u8, 0xa6), byte);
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

    // Fused saturating narrow stores: every narrowing width, 4 channel counts.
    inline for (.{
        .{ u16, u8 },  .{ u16, i8 },  .{ i16, u8 },  .{ i16, i8 },
        .{ u32, u8 },  .{ u32, u16 }, .{ u32, i16 }, .{ i32, u8 },
        .{ i32, u16 }, .{ i32, i16 }, .{ u64, i32 }, .{ i64, u8 },
    }) |pair| {
        inline for (.{ 2, 3, 4, 8 }) |channels| {
            inline for (.{ 16, 32, 64, 128 }) |vec_bytes| {
                try verifyFusedGuardMatrix(pair[0], pair[1], channels, vec_bytes, live_in, live_out, rw_ro);
            }
        }
    }

    // 24-bit packing: every width writes exactly three bytes per word.
    inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |N| try verifyU24GuardMatrix(N, live_out, rw_ro);
}

// Moved from `src/interleaved_tests.zig`: all `mmap`/`mprotect` coverage belongs here.
test "layout interleaved full and tail stores stay within protected pages" {
    if (builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const input = try std.posix.mmap(null, page * 2, .{ .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(input);
    const output = try std.posix.mmap(null, page * 2, .{ .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(output);
    if (std.posix.system.mprotect(@ptrCast(@alignCast(input.ptr + page)), page, .{}) != 0 or
        std.posix.system.mprotect(@ptrCast(@alignCast(output.ptr + page)), page, .{}) != 0) return error.ProtectFailed;
    inline for (.{ 8, 16 }) |lanes| {
        const D = z.Block(u8, .{ .fixed = lanes });
        inline for (.{ 2, 3, 4, 8 }) |channels| {
            for (1..D.N) |frames| {
                const bytes = frames * channels;
                const src = input[page - bytes .. page];
                const dst = output[page - bytes .. page];
                for (src, 0..) |*v, i| v.* = @intCast(i + 1);
                @memset(output[0..page], 0xee);
                const tail: D.Tail = .{ .offset = 0, .len = frames };
                const values = tail.loadInterleavedOr(channels, src, @splat(0xaa));
                tail.storeInterleaved(channels, dst, values);
                try std.testing.expectEqualSlices(u8, src, dst);
                try std.testing.expectEqual(@as(u8, 0xee), output[page - bytes - 1]);
            }
        }
        var empty = D.chunks(0);
        try std.testing.expect(empty.full() == null and empty.tail() == null);
    }

    inline for (.{ u8, i8, u16, i16 }) |T| {
        const D = z.Block(T, .{ .fixed = 32 / @sizeOf(T) });
        const Bits = @Int(.unsigned, @bitSizeOf(T));
        var planes: [3]D.V = undefined;
        for (&planes, 0..) |*plane, c| {
            var lanes: [D.N]T = undefined;
            for (&lanes, 0..) |*lane, i| lane.* = @bitCast(@as(Bits, @truncate(0xa731 + c * 0x6973 + i * 0x763)));
            plane.* = lanes;
        }
        std.mem.doNotOptimizeAway(&planes);
        const expected: [3][D.N]T = @bitCast(planes);
        for ([_]usize{ 0, @sizeOf(T) }) |gap| {
            const bytes = 3 * D.N * @sizeOf(T);
            const start = page - gap - bytes;
            @memset(output[0..page], 0xee);
            const out: []T = @ptrCast(@alignCast(output[start..][0..bytes]));
            D.storeInterleaved(3, out, planes);
            for (out, 0..) |value, i| try std.testing.expectEqual(expected[i % 3][i / 3], value);
            for (output[start - @sizeOf(T) .. start]) |byte| try std.testing.expectEqual(@as(u8, 0xee), byte);
            for (output[page - gap .. page]) |byte| try std.testing.expectEqual(@as(u8, 0xee), byte);
        }
    }

    const Wide = z.Block(i32, .{ .fixed = 8 });
    var planes: [4]Wide.V = .{ Wide.splat(-5), Wide.splat(123), Wide.splat(256), Wide.splat(100_000) };
    std.mem.doNotOptimizeAway(&planes);
    @memset(output[0..page], 0xee);
    const out = output[page - 32 .. page];
    Wide.storeInterleavedNarrowSat(u8, 4, out, planes);
    try std.testing.expectEqualSlices(u8, &([_]u8{ 0, 123, 255, 255 } ** 8), out);
    try std.testing.expectEqual(@as(u8, 0xee), output[page - 33]);

    inline for (.{ 4, 8 }) |lanes| {
        const Packed = z.Block(u32, .{ .fixed = lanes });
        var words = Packed.splat(0xa0ff_8001);
        std.mem.doNotOptimizeAway(&words);
        @memset(output[0..page], 0xee);
        const bytes = 3 * lanes;
        const packed_out = output[page - bytes .. page];
        Packed.storeU24Le(packed_out, words);
        try std.testing.expectEqualSlices(u8, &([_]u8{ 1, 128, 255 } ** lanes), packed_out);
        try std.testing.expectEqual(@as(u8, 0xee), output[page - bytes - 1]);
    }
}
