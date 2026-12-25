const std = @import("std");
const z = @import("root.zig");

fn scalar(comptime T: type, value: usize) T {
    if (@typeInfo(T) == .float) return @floatFromInt(value);
    return @intCast(value);
}

test "layout interleaved full memory has independent frame/channel order" {
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64, f32, f64 }) |T| {
        const D = z.Block(T, .{ .fixed = 4 });
        inline for (.{ 2, 3, 4, 8 }) |channels| {
            var frames_data: [D.N * channels + 2]T = @splat(scalar(T, 99));
            for (frames_data[1 .. frames_data.len - 1], 0..) |*v, i| v.* = scalar(T, i + 1);
            const planes = D.loadInterleaved(channels, frames_data[1..]);
            inline for (0..channels) |c| {
                const values: [D.N]T = planes[c];
                for (0..D.N) |lane| try std.testing.expectEqual(scalar(T, lane * channels + c + 1), values[lane]);
            }
            var different: [channels]D.V = undefined;
            inline for (0..channels) |c| {
                var values: [D.N]T = undefined;
                for (&values, 0..) |*v, lane| v.* = scalar(T, c * 7 + lane);
                different[c] = values;
            }
            D.storeInterleaved(channels, frames_data[1..], different);
            for (frames_data[1 .. frames_data.len - 1], 0..) |v, i| {
                try std.testing.expectEqual(scalar(T, (i % channels) * 7 + i / channels), v);
            }
            try std.testing.expectEqual(scalar(T, 99), frames_data[0]);
            try std.testing.expectEqual(scalar(T, 99), frames_data[frames_data.len - 1]);
        }
    }
}

// Keep the scalar Wasm Debug lowering of each case in a separate function.
noinline fn checkFixedWidth(comptime lanes: usize, comptime channels: usize) !void {
    const D = z.Block(u8, .{ .fixed = lanes });
    var frames_data: [lanes * channels]u8 = undefined;
    for (&frames_data, 0..) |*v, i| v.* = @truncate(i * 37 + 11);
    const planes = D.loadInterleaved(channels, &frames_data);
    inline for (0..channels) |c| {
        const values: [lanes]u8 = planes[c];
        for (0..lanes) |lane| try std.testing.expectEqual(frames_data[lane * channels + c], values[lane]);
    }
    var out: [lanes * channels]u8 = undefined;
    D.storeInterleaved(channels, &out, planes);
    try std.testing.expectEqualSlices(u8, &frames_data, &out);
}

test "layout interleaved supports fixed widths through sixty four lanes" {
    inline for (.{ 1, 2, 8, 16, 32, 64 }) |lanes| {
        inline for (.{ 2, 3, 4, 8 }) |channels| try checkFixedWidth(lanes, channels);
    }
}

noinline fn checkNarrowStore(comptime T: type, comptime U: type, comptime lanes: usize, comptime channels: usize) !void {
    const D = z.Block(T, .{ .fixed = lanes });
    const points = [_]i128{ std.math.minInt(T), -32769, -1, 0, 1, 15, 127, 128, 254, 255, 256, 32767, 32768, 65535, std.math.maxInt(T) };
    for (0..points.len) |offset| {
        var inputs: [channels][lanes]T = undefined;
        for (&inputs, 0..) |*plane, channel| for (plane, 0..) |*sample, lane| {
            const wide = points[(offset + channel * lanes + lane) % points.len];
            sample.* = @intCast(std.math.clamp(wide, std.math.minInt(T), std.math.maxInt(T)));
        };
        std.mem.doNotOptimizeAway(&inputs);
        var values: [channels]D.V = undefined;
        inline for (&values, inputs) |*plane, samples| plane.* = samples;
        const sentinel: U = std.math.maxInt(U) - 1;
        var dst: [channels * lanes + 2]U = @splat(sentinel);
        D.storeInterleavedNarrowSat(U, channels, dst[1..], values);
        for (dst[1 .. dst.len - 1], 0..) |value, i| {
            const input: i128 = inputs[i % channels][i / channels];
            const expected: U = @intCast(std.math.clamp(input, std.math.minInt(U), std.math.maxInt(U)));
            try std.testing.expectEqual(expected, value);
        }
        try std.testing.expectEqual(sentinel, dst[0]);
        try std.testing.expectEqual(sentinel, dst[dst.len - 1]);
    }
}

test "layout interleaved saturating narrow preserves channel order and destination bounds" {
    try checkNarrowStore(i32, u8, 8, 4);
    try checkNarrowStore(i16, i8, 16, 2);
    try checkNarrowStore(u64, i16, 4, 3);
    try checkNarrowStore(u32, u8, 2, 8);
    const D = z.Block(i32, .{ .fixed = 8 });
    const out = comptime blk: {
        var bytes: [32]u8 = undefined;
        D.storeInterleavedNarrowSat(u8, 4, &bytes, .{ D.splat(-1), D.splat(15), D.splat(256), D.splat(32) });
        break :blk bytes;
    };
    try std.testing.expectEqualSlices(u8, &([_]u8{ 0, 15, 255, 32 } ** 8), &out);
}

noinline fn checkU24Store(comptime lanes: usize) !void {
    const D = z.Block(u32, .{ .fixed = lanes });
    var words: [lanes]u32 = undefined;
    for (&words, 0..) |*word, i| word.* = 0x8012_3456 +% (@as(u32, @intCast(i)) *% 0x1fab_cdef);
    std.mem.doNotOptimizeAway(&words);
    var out: [3 * lanes + 2]u8 = @splat(0xa5);
    D.storeU24Le(out[1..], words);
    for (words, 0..) |word, i| {
        const bytes = out[1 + 3 * i ..][0..3];
        try std.testing.expectEqual(@as(u24, @truncate(word)), std.mem.readInt(u24, bytes, .little));
    }
    try std.testing.expectEqual(@as(u8, 0xa5), out[0]);
    try std.testing.expectEqual(@as(u8, 0xa5), out[out.len - 1]);
}

test "layout interleaved writes only the low three bytes of each packed word" {
    inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |lanes| try checkU24Store(lanes);
    const D = z.Block(u32, .{ .fixed = 8 });
    const out = comptime blk: {
        var bytes: [24]u8 = undefined;
        D.storeU24Le(&bytes, D.splat(0xfe12_3456));
        break :blk bytes;
    };
    try std.testing.expectEqualSlices(u8, &([_]u8{ 0x56, 0x34, 0x12 } ** 8), &out);
}

test "layout interleaved chunk offsets tails and inactive fill are exact" {
    const D = z.Block(u16, .{ .fixed = 8 });
    inline for (.{ 2, 3, 4, 8 }) |channels| {
        for (0..D.N * 3) |frames| {
            var frames_data: [D.N * 3 * channels + 2]u16 = undefined;
            var output: [D.N * 3 * channels + 2]u16 = @splat(0xffff);
            for (&frames_data, 0..) |*v, i| v.* = @intCast(i * 3 + 2);
            const src = frames_data[1..][0 .. frames * channels];
            const dst = output[1..][0 .. frames * channels];
            var chunks = D.chunks(frames);
            while (chunks.full()) |block| {
                const values = block.loadInterleaved(channels, src);
                block.storeInterleaved(channels, dst, values);
            }
            if (chunks.tail()) |tail| {
                var fill: [channels]u16 = undefined;
                inline for (0..channels) |c| fill[c] = @intCast(60000 + c);
                const values = tail.loadInterleavedOr(channels, src, fill);
                inline for (0..channels) |c| {
                    const plane: [D.N]u16 = values[c];
                    for (0..D.N) |lane| {
                        const expected = if (lane < tail.len) src[(tail.offset + lane) * channels + c] else fill[c];
                        try std.testing.expectEqual(expected, plane[lane]);
                    }
                }
                tail.storeInterleaved(channels, dst, values);
            }
            try std.testing.expect(chunks.tail() == null);
            try std.testing.expectEqualSlices(u16, src, dst);
            try std.testing.expectEqual(@as(u16, 0xffff), output[0]);
            for (output[1 + frames * channels ..]) |v| try std.testing.expectEqual(@as(u16, 0xffff), v);
        }
    }
}

test "layout interleaved preserves floating bit patterns" {
    const D = z.Block(f32, .{ .fixed = 4 });
    const bits = [_]u32{ 0, 0x80000000, 0x7fc01234, 0x7f801234, 0x7f800000, 0xff800000, 1, 0x80000001, 0x00800000, 0x80800000, 0x3f800000, 0xbf800000, 0x7fffffff, 0xffffffff, 0x7f7fffff, 0xff7fffff };
    var input: [bits.len]f32 = undefined;
    for (&input, bits) |*value, raw| value.* = @bitCast(raw);
    const planes = D.loadInterleaved(4, &input);
    var out: [bits.len]f32 = undefined;
    D.storeInterleaved(4, &out, planes);
    for (out, bits) |value, raw| try std.testing.expectEqual(raw, @as(u32, @bitCast(value)));
}

test "layout interleaved floating tails preserve signaling NaNs and channel fill" {
    inline for (.{ f32, f64 }) |T| {
        const Bits = std.meta.Int(.unsigned, @bitSizeOf(T));
        const patterns = if (T == f32)
            [_]Bits{ 0, 0x80000000, 0x7f801234, 0x7fc01234, 0x7f800000, 0xff800000, 1, 0x80000001 }
        else
            [_]Bits{ 0, 0x8000000000000000, 0x7ff0000000001234, 0x7ff8000000001234, 0x7ff0000000000000, 0xfff0000000000000, 1, 0x8000000000000001 };
        const D = z.Block(T, .{ .fixed = 8 });
        inline for (.{ 2, 3, 4, 8 }) |channels| {
            var input: [10 * channels]T = undefined;
            for (&input, 0..) |*value, i| value.* = @bitCast(patterns[i % patterns.len]);
            var fill: [channels]T = undefined;
            inline for (0..channels) |c| fill[c] = @bitCast(patterns[c]);
            for (1..D.N) |frames| {
                const tail: D.Tail = .{ .offset = 2, .len = frames };
                const src = input[0 .. (frames + 2) * channels];
                const planes = tail.loadInterleavedOr(channels, src, fill);
                inline for (0..channels) |c| {
                    const values: [D.N]T = planes[c];
                    for (values, 0..) |value, lane| {
                        const expected = if (lane < frames) src[(lane + 2) * channels + c] else fill[c];
                        try std.testing.expectEqual(@as(Bits, @bitCast(expected)), @as(Bits, @bitCast(value)));
                    }
                }
                var out: [10 * channels]T = @splat(@bitCast(patterns[2]));
                tail.storeInterleaved(channels, out[0..src.len], planes);
                for (out, 0..) |value, i| {
                    const expected = if (i >= 2 * channels and i < src.len) @as(Bits, @bitCast(src[i])) else patterns[2];
                    try std.testing.expectEqual(expected, @as(Bits, @bitCast(value)));
                }
            }
        }
    }
}

test "layout interleaved three-channel loads read only the declared frames" {
    const builtin = @import("builtin");
    if (builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const live = mapping[page..][0..page];
    if (std.posix.system.mprotect(@ptrCast(@alignCast(live.ptr)), page, .{ .READ = true, .WRITE = true }) != 0)
        return error.ProtectFailed;

    inline for (.{ .{ u8, 16 }, .{ i8, 16 }, .{ u8, 32 }, .{ i8, 32 }, .{ u16, 16 }, .{ i16, 16 } }) |layout| {
        const T, const lanes = layout;
        const D = z.Block(T, .{ .fixed = lanes });
        const Bits = @Int(.unsigned, @bitSizeOf(T));
        const folded = comptime D.loadInterleaved(3, &([_]T{ 1, 2, 3 } ** D.N));
        for (folded, 1..) |plane, channel|
            try std.testing.expectEqual(D.splat(@intCast(channel)), plane);
        for (0..2) |offset| {
            const bytes = (D.N + offset) * 3 * @sizeOf(T);
            for ([_][]u8{ live[0..bytes], live[page - bytes ..] }) |span| {
                const src: []T = @ptrCast(@alignCast(span));
                for (src, 0..) |*value, i| value.* = @bitCast(@as(Bits, @truncate(i * 1013 + 127)));
                std.mem.doNotOptimizeAway(src.ptr);
                const block: D.Full = .{ .offset = offset };
                const planes = block.loadInterleaved(3, src);
                for (planes, 0..) |plane, channel| {
                    const values: [D.N]T = plane;
                    for (values, 0..) |value, lane|
                        try std.testing.expectEqual(src[3 * (offset + lane) + channel], value);
                }
            }
        }
    }
}

test "layout interleaved full and tail stores stay within protected pages" {
    const builtin = @import("builtin");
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

noinline fn checkVectorWidthAndOffsets(comptime T: type, comptime vec_bytes: usize, comptime channels: usize) !void {
    const D = z.Block(T, .{ .fixed = vec_bytes / @sizeOf(T) });
    const Bits = @Int(.unsigned, @bitSizeOf(T));
    const total = D.N * channels;
    var raw_src: [(total + 5) * @sizeOf(T) + 31]u8 align(32) = undefined;
    var raw_dst: [(total + 5) * @sizeOf(T) + 31]u8 align(32) = undefined;
    const align_offsets = [_]usize{ 0, @sizeOf(T), @min(@as(usize, 3), @sizeOf(T)) };
    for (align_offsets) |raw_off| {
        const byte_off = std.mem.alignForward(usize, raw_off, @alignOf(T));
        const src_buf: []T = @ptrCast(@alignCast(raw_src[byte_off..][0 .. (total + 5) * @sizeOf(T)]));
        const dst_buf: []T = @ptrCast(@alignCast(raw_dst[byte_off..][0 .. (total + 5) * @sizeOf(T)]));
        const sentinel_bits: Bits = @truncate(0xa55a_5aa5_f00f_0ff0);
        const sentinel: T = @bitCast(sentinel_bits);
        for (src_buf, 0..) |*slot, i| {
            const raw: Bits = @truncate((@as(u64, i) *% 0x9e37_79b9_7f4a_7c15) ^ 0x55aa_33cc_1234_5678);
            slot.* = @bitCast(raw);
        }
        for ([_]usize{ 0, 1, 2 }) |elem_off| {
            const src = src_buf[elem_off..][0..total];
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
            @memset(dst_buf, sentinel);
            const dst = dst_buf[elem_off + 1 ..][0..total];
            D.storeInterleaved(channels, dst, planes);
            for (dst, src) |got, exp| {
                try std.testing.expectEqual(@as(Bits, @bitCast(exp)), @as(Bits, @bitCast(got)));
            }
            try std.testing.expectEqual(sentinel_bits, @as(Bits, @bitCast(dst_buf[elem_off])));
            try std.testing.expectEqual(sentinel_bits, @as(Bits, @bitCast(dst_buf[elem_off + 1 + total])));
        }
    }
}

test "layout interleaved full matrix across 10 types, 4 channels, 16/32/64B widths and unaligned offsets" {
    inline for (.{ u8, i8, u16, i16, u32, i32, f32, u64, i64, f64 }) |T| {
        inline for (.{ 16, 32, 64 }) |vec_bytes| {
            inline for (.{ 2, 3, 4, 8 }) |channels| {
                try checkVectorWidthAndOffsets(T, vec_bytes, channels);
            }
        }
    }
}

test "layout interleaved preserves exact float bit patterns (-0.0, qNaN, sNaN) across all channels and widths" {
    @setEvalBranchQuota(200_000);
    inline for (.{ f32, f64 }) |T| {
        const Bits = @Int(.unsigned, @bitSizeOf(T));
        const special: [8]Bits = if (T == f32) .{
            0x0000_0000, 0x8000_0000, 0x7fc0_1234, 0xffc0_5678,
            0x7f80_0001, 0xff80_0042, 0x0000_0001, 0xff80_0000,
        } else .{
            0x0000_0000_0000_0000, 0x8000_0000_0000_0000, 0x7ff8_0000_1234_5678, 0xfff8_0000_8765_4321,
            0x7ff0_0000_0000_0001, 0xfff0_0000_0000_0042, 0x0000_0000_0000_0001, 0xfff0_0000_0000_0000,
        };
        inline for (.{ 16, 32 }) |vec_bytes| {
            const D = z.Block(T, .{ .fixed = vec_bytes / @sizeOf(T) });
            inline for (.{ 2, 3, 4, 8 }) |channels| {
                var src: [D.N * channels]T = undefined;
                for (&src, 0..) |*slot, i| {
                    // Mix unique payload bits into NaNs while preserving exact special classes.
                    const base = special[i % special.len];
                    const tweaked: Bits = if ((i % special.len) == 2 or (i % special.len) == 4)
                        base | @as(Bits, @intCast(i + 1))
                    else
                        base;
                    slot.* = @bitCast(tweaked);
                }
                std.mem.doNotOptimizeAway(&src);
                const planes = D.loadInterleaved(channels, &src);
                inline for (0..channels) |c| {
                    const plane: [D.N]T = planes[c];
                    for (0..D.N) |lane| {
                        try std.testing.expectEqual(
                            @as(Bits, @bitCast(src[lane * channels + c])),
                            @as(Bits, @bitCast(plane[lane])),
                        );
                    }
                }
                var dst: [D.N * channels]T = undefined;
                D.storeInterleaved(channels, &dst, planes);
                for (dst, src) |got, exp| {
                    try std.testing.expectEqual(@as(Bits, @bitCast(exp)), @as(Bits, @bitCast(got)));
                }
            }
        }
    }
}

test "layout interleaved comptime evaluation matches runtime across 10 types and 4 channels" {
    @setEvalBranchQuota(500_000);
    inline for (.{ u8, i8, u16, i16, u32, i32, f32, u64, i64, f64 }) |T| {
        const D = z.Block(T, .{ .fixed = 32 / @sizeOf(T) });
        const Bits = @Int(.unsigned, @bitSizeOf(T));
        inline for (.{ 2, 3, 4, 8 }) |channels| {
            const ct = comptime blk: {
                @setEvalBranchQuota(200_000);
                var src: [D.N * channels]T = undefined;
                for (&src, 0..) |*slot, i| slot.* = scalar(T, (i * 5 + 3) % 97);
                const planes = D.loadInterleaved(channels, &src);
                var dst: [D.N * channels]T = undefined;
                D.storeInterleaved(channels, &dst, planes);
                break :blk .{ .src = src, .planes = planes, .dst = dst };
            };
            var rt_src = ct.src;
            std.mem.doNotOptimizeAway(&rt_src);
            const rt_planes = D.loadInterleaved(channels, &rt_src);
            inline for (0..channels) |c| {
                const ct_p: [D.N]T = ct.planes[c];
                const rt_p: [D.N]T = rt_planes[c];
                for (0..D.N) |lane| {
                    try std.testing.expectEqual(@as(Bits, @bitCast(ct_p[lane])), @as(Bits, @bitCast(rt_p[lane])));
                }
            }
            var rt_dst: [D.N * channels]T = undefined;
            D.storeInterleaved(channels, &rt_dst, rt_planes);
            for (ct.dst, rt_dst) |exp, got| {
                try std.testing.expectEqual(@as(Bits, @bitCast(exp)), @as(Bits, @bitCast(got)));
            }
        }
    }
}

fn TailRuntime(comptime T: type, comptime N: usize, comptime channels: usize) type {
    const D = z.Block(T, .{ .fixed = N });
    return struct {
        noinline fn loadOr(src: []const T, offset: usize, len: usize, fill: [channels]T) [channels]D.V {
            const tail: D.Tail = .{ .offset = offset, .len = len };
            return tail.loadInterleavedOr(channels, src, fill);
        }
        noinline fn store(dst: []T, offset: usize, len: usize, values: [channels]D.V) void {
            const tail: D.Tail = .{ .offset = offset, .len = len };
            tail.storeInterleaved(channels, dst, values);
        }
    };
}

noinline fn checkTailMatrix(comptime T: type, comptime N: usize, comptime channels: usize) !void {
    const R = TailRuntime(T, N, channels);
    const Bits = @Int(.unsigned, @bitSizeOf(T));
    const fill_base: [8]Bits = if (T == f32) .{
        0x8000_0000, 0x7fc0_1234, 0x7f80_0001, 0xff80_0042,
        0xffc0_5678, 0x0000_0001, 0x7f80_0000, 0xff80_0000,
    } else if (T == f64) .{
        0x8000_0000_0000_0000, 0x7ff8_0000_1234_5678, 0x7ff0_0000_0000_0001, 0xfff0_0000_0000_0042,
        0xfff8_0000_8765_4321, 0x0000_0000_0000_0001, 0x7ff0_0000_0000_0000, 0xfff0_0000_0000_0000,
    } else .{
        @truncate(0xfedc_ba98_7654_3210), @truncate(0x8000_0000_0000_0001),
        @truncate(0x7fff_ffff_ffff_fffe), @truncate(0xdead_beef_cafe_babe),
        @truncate(0x0123_4567_89ab_cdef), @truncate(0x5555_aaaa_5555_aaaa),
        @truncate(0xcafe_f00d_1234_5678), @truncate(0xaaaa_5555_aaaa_5555),
    };
    const sentinel_bits: Bits = @truncate(0xa55a_5aa5_3cc3_c33c);
    const sentinel: T = @bitCast(sentinel_bits);

    var fill: [channels]T = undefined;
    inline for (0..channels) |c| fill[c] = @bitCast(fill_base[c]);

    var src_buf: [(N + 3) * channels]T = undefined;
    for (&src_buf, 0..) |*slot, i| {
        const raw: Bits = if (T == f32 or T == f64)
            fill_base[i % fill_base.len] ^ @as(Bits, @intCast((i + 1) & 0x1f))
        else
            @truncate((@as(u64, i + 1) *% 0x9e37_79b9_7f4a_7c15) ^ 0xd1b5_4a32_d192_ed03);
        slot.* = @bitCast(raw);
    }
    std.mem.doNotOptimizeAway(&src_buf);

    for ([_]usize{ 0, 1 }) |frame_off| for (1..N) |frames| {
        const slice_len = (frame_off + frames) * channels;
        const planes = R.loadOr(src_buf[0..slice_len], frame_off, frames, fill);
        inline for (0..channels) |c| {
            const plane: [N]T = planes[c];
            for (0..N) |lane| {
                const exp: T = if (lane < frames) src_buf[(frame_off + lane) * channels + c] else fill[c];
                try std.testing.expectEqual(@as(Bits, @bitCast(exp)), @as(Bits, @bitCast(plane[lane])));
            }
        }
        var dst_buf: [(N + 3) * channels]T = @splat(sentinel);
        R.store(dst_buf[0..slice_len], frame_off, frames, planes);
        for (dst_buf, 0..) |got, i| {
            const in_range = i >= frame_off * channels and i < (frame_off + frames) * channels;
            const exp_bits = if (in_range) @as(Bits, @bitCast(src_buf[i])) else sentinel_bits;
            try std.testing.expectEqual(exp_bits, @as(Bits, @bitCast(got)));
        }
    };
}

test "layout interleaved tail loadInterleavedOr and storeInterleaved cover all 10 types, 4 channels, widths and tail lengths" {
    @setEvalBranchQuota(500_000);
    inline for (.{ u8, i8, u16, i16, u32, i32, f32, u64, i64, f64 }) |T| {
        inline for (.{ 16, 32, 64 }) |vec_bytes| {
            inline for (.{ 2, 3, 4, 8 }) |channels| {
                try checkTailMatrix(T, vec_bytes / @sizeOf(T), channels);
            }
        }
    }
    inline for (.{ 2, 3, 4, 8 }) |channels| {
        try checkTailMatrix(u8, 8, channels);
        try checkTailMatrix(i8, 8, channels);
        try checkTailMatrix(u16, 4, channels);
        try checkTailMatrix(i16, 4, channels);
        try checkTailMatrix(u32, 2, channels);
        try checkTailMatrix(f32, 2, channels);
    }

    // Comptime evaluation of Tail.loadInterleavedOr and Tail.storeInterleaved.
    inline for (.{ u8, i16, f32, f64 }) |T| {
        const D = z.Block(T, .{ .fixed = 4 });
        const Bits = @Int(.unsigned, @bitSizeOf(T));
        inline for (.{ 2, 3, 4, 8 }) |channels| {
            const ct = comptime blk: {
                var src: [3 * channels]T = undefined;
                for (&src, 0..) |*slot, i| slot.* = scalar(T, i + 10);
                var fill: [channels]T = undefined;
                for (&fill, 0..) |*slot, c| slot.* = scalar(T, 100 + c);
                const tail: D.Tail = .{ .offset = 0, .len = 3 };
                const planes = tail.loadInterleavedOr(channels, &src, fill);
                var dst: [3 * channels]T = undefined;
                tail.storeInterleaved(channels, &dst, planes);
                break :blk .{ .src = src, .dst = dst };
            };
            for (ct.src, ct.dst) |exp, got| {
                try std.testing.expectEqual(@as(Bits, @bitCast(exp)), @as(Bits, @bitCast(got)));
            }
        }
    }
}
