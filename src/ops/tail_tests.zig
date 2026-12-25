const std = @import("std");
const Block = @import("../block.zig").Block;

fn payloadBits(comptime T: type, index: usize) @Int(.unsigned, @bitSizeOf(T)) {
    if (comptime T == f32) {
        const specials = [_]u32{
            0x8000_0000, // -0.0
            0x7fc1_2345, // +qNaN payload
            0xffc0_0123, // -qNaN payload
            0x7f80_0001, // +sNaN payload
            0xff80_0000, // -Inf
            0x7f80_0000, // +Inf
            0x3f80_0000, // 1.0
            0xbf80_0000, // -1.0
        };
        if (index < specials.len) return specials[index];
        return @as(u32, @intCast(index)) *% 0x9e37_79b9 +% 0x1357_2468;
    }
    if (comptime T == f64) {
        const specials = [_]u64{
            0x8000_0000_0000_0000, // -0.0
            0x7ff8_1234_5678_9abc, // +qNaN payload
            0xfff8_00ab_cdef_0123, // -qNaN payload
            0x7ff0_0000_0000_0001, // +sNaN payload
            0xfff0_0000_0000_0000, // -Inf
            0x7ff0_0000_0000_0000, // +Inf
            0x3ff0_0000_0000_0000, // 1.0
            0xbff0_0000_0000_0000, // -1.0
        };
        if (index < specials.len) return specials[index];
        return @as(u64, @intCast(index)) *% 0x9e37_79b9_7f4a_7c15 +% 0x1234_5678_9abc_def0;
    }
    return @truncate(@as(u64, @intCast(index + 1)) *% 0x5f68_2210_9372_9ca1 +% 0xa5);
}

fn fillCandidates(comptime T: type) [5]@Int(.unsigned, @bitSizeOf(T)) {
    const U = @Int(.unsigned, @bitSizeOf(T));
    if (comptime T == f32) return .{ 0, 0x8000_0000, 0x7fc0_beef, 0x7f80_0001, 0xffc1_2345 };
    if (comptime T == f64) return .{
        0,
        0x8000_0000_0000_0000,
        0x7ff8_0000_0000_beef,
        0x7ff0_0000_0000_0001,
        0xfff8_1234_5678_9abc,
    };
    const all_ones: U = std.math.maxInt(U);
    return .{
        0,
        all_ones,
        @truncate(@as(u64, 0x1234_5678_9abc_def0)),
        @truncate(@as(u64, 0x8000_0000_0000_0081)),
        @truncate(@as(u64, 0x5a5a_a5a5_3c3c_c3c3)),
    };
}

fn Runtime(comptime T: type, comptime N: usize) type {
    const D = Block(T, .{ .fixed = N });
    return struct {
        noinline fn loadOr(src: []const T, offset: usize, len: usize, fill: T) D.V {
            const t: D.Tail = .{ .offset = offset, .len = len };
            return t.loadOr(src, fill);
        }
        noinline fn store(dst: []T, offset: usize, len: usize, value: D.V) void {
            const t: D.Tail = .{ .offset = offset, .len = len };
            t.store(dst, value);
        }
        noinline fn activeBits(len: usize) u64 {
            const t: D.Tail = .{ .offset = 0, .len = len };
            return t.active().toBits();
        }
        noinline fn activeSelect(len: usize, yes: D.V, no: D.V) D.V {
            const t: D.Tail = .{ .offset = 0, .len = len };
            return t.active().select(yes, no);
        }
    };
}

fn checkWidth(comptime T: type, comptime N: usize) !void {
    const U = @Int(.unsigned, @bitSizeOf(T));
    const D = Block(T, .{ .fixed = N });
    const R = Runtime(T, N);
    const sentinel_bits: U = @truncate(@as(u64, 0xa55a_a55a_5aa5_5aa5));
    const fills = fillCandidates(T);

    var src_buf: [N + 16]T = undefined;
    var dst_buf: [N + 16]T = undefined;
    for (&src_buf, 0..) |*slot, i| slot.* = @bitCast(payloadBits(T, i));

    var vec_bits: [N]U = undefined;
    for (&vec_bits, 0..) |*slot, i| slot.* = payloadBits(T, i + 3);
    const value: D.V = @bitCast(vec_bits);

    for (1..N) |len| {
        for ([_]usize{ 0, 1, 3, 7 }) |offset| {
            // Exact loadOr + bit-exact fill preservation (including -0.0 and NaN payloads).
            for (fills) |fill_bits| {
                const fill: T = @bitCast(fill_bits);
                const actual: [N]U = @bitCast(R.loadOr(src_buf[0 .. offset + len], offset, len, fill));
                for (0..N) |i| {
                    const expected: U = if (i < len) @bitCast(src_buf[offset + i]) else fill_bits;
                    try std.testing.expectEqual(expected, actual[i]);
                }
            }

            // Exact store + untouched leading/trailing sentinels.
            @memset(&dst_buf, @as(T, @bitCast(sentinel_bits)));
            R.store(dst_buf[0 .. offset + len], offset, len, value);
            for (0..offset) |i| try std.testing.expectEqual(sentinel_bits, @as(U, @bitCast(dst_buf[i])));
            for (0..len) |i| try std.testing.expectEqual(vec_bits[i], @as(U, @bitCast(dst_buf[offset + i])));
            for (offset + len..dst_buf.len) |i| try std.testing.expectEqual(sentinel_bits, @as(U, @bitCast(dst_buf[i])));
        }
    }

    // Tail.active() across 0..=N and out-of-range clamping.
    var no_bits: [N]U = undefined;
    for (&no_bits, 0..) |*slot, i| slot.* = payloadBits(T, i + 17);
    const no_vec: D.V = @bitCast(no_bits);
    for (0..N + 3) |len| {
        const clamped = @min(len, N);
        const expected_bits: u64 = if (clamped == 64)
            std.math.maxInt(u64)
        else
            (@as(u64, 1) << @intCast(clamped)) - 1;
        try std.testing.expectEqual(expected_bits, R.activeBits(len));
        const selected: [N]U = @bitCast(R.activeSelect(len, value, no_vec));
        for (0..N) |i| {
            try std.testing.expectEqual(if (i < clamped) vec_bits[i] else no_bits[i], selected[i]);
        }
    }

    // Full D.chunks() streaming loop across short/medium lengths with non-multiple tails.
    var stream_src: [2 * N + 8]T = undefined;
    var stream_dst: [2 * N + 8]T = undefined;
    for (&stream_src, 0..) |*slot, i| slot.* = @bitCast(payloadBits(T, i + 5));
    for (0..2 * N + 4) |total| {
        @memset(&stream_dst, @as(T, @bitCast(sentinel_bits)));
        const s = stream_src[1..][0..total];
        const d = stream_dst[1..][0..total];
        var chunks = D.chunks(total);
        while (chunks.full()) |chunk| chunk.store(d, chunk.load(s));
        if (chunks.tail()) |tail| {
            const v = tail.loadOr(s, @bitCast(fills[1]));
            tail.store(d, v);
        }
        try std.testing.expectEqual(sentinel_bits, @as(U, @bitCast(stream_dst[0])));
        for (0..total) |i| try std.testing.expectEqual(@as(U, @bitCast(s[i])), @as(U, @bitCast(d[i])));
        for (1 + total..stream_dst.len) |i| try std.testing.expectEqual(sentinel_bits, @as(U, @bitCast(stream_dst[i])));
    }
}

test "Tail loadOr, store, and active are bit-exact across all 10 types and 128b/256b widths" {
    inline for (.{ u8, i8, u16, i16, u32, i32, f32, u64, i64, f64 }) |T| {
        try checkWidth(T, 16 / @sizeOf(T));
        try checkWidth(T, 32 / @sizeOf(T));
    }
}

test "Tail loadOr, store, and active cover narrow and 512-bit fixed widths" {
    inline for (.{ u8, i8 }) |T| {
        try checkWidth(T, 2);
        try checkWidth(T, 4);
        try checkWidth(T, 8);
        try checkWidth(T, 64);
    }
    inline for (.{ u16, i16 }) |T| {
        try checkWidth(T, 2);
        try checkWidth(T, 4);
        try checkWidth(T, 32);
    }
    inline for (.{ u32, i32, f32 }) |T| {
        try checkWidth(T, 2);
        try checkWidth(T, 16);
    }
    inline for (.{ u64, i64, f64 }) |T| {
        try checkWidth(T, 8);
    }
}

test "Tail loadOr, store, and active evaluate identically at comptime" {
    const res_u8 = comptime blk: {
        const D = Block(u8, .{ .fixed = 32 });
        const src = [_]u8{ 10, 20, 30, 40, 50, 60, 70 };
        const t: D.Tail = .{ .offset = 2, .len = 5 };
        const v = t.loadOr(&src, 0xee);
        var dst = [_]u8{0xaa} ** 9;
        t.store(&dst, v);
        break :blk .{ v, dst, t.active().toBits() };
    };
    const loaded_u8: [32]u8 = res_u8[0];
    try std.testing.expectEqualSlices(u8, &.{ 30, 40, 50, 60, 70 }, loaded_u8[0..5]);
    for (loaded_u8[5..]) |b| try std.testing.expectEqual(@as(u8, 0xee), b);
    try std.testing.expectEqual([9]u8{ 0xaa, 0xaa, 30, 40, 50, 60, 70, 0xaa, 0xaa }, res_u8[1]);
    try std.testing.expectEqual(@as(u64, 0b11111), res_u8[2]);

    const res_f32 = comptime blk: {
        const D = Block(f32, .{ .fixed = 8 });
        const neg_zero: f32 = @bitCast(@as(u32, 0x8000_0000));
        const qnan: f32 = @bitCast(@as(u32, 0x7fc1_2345));
        const src = [_]f32{ 1.0, neg_zero, qnan };
        const t: D.Tail = .{ .offset = 0, .len = 3 };
        const v = t.loadOr(&src, neg_zero);
        var dst = [_]f32{99.0} ** 5;
        t.store(&dst, v);
        break :blk .{ @as([8]u32, @bitCast(v)), @as([5]u32, @bitCast(dst)), t.active().toBits() };
    };
    const loaded_f32: [8]u32 = res_f32[0];
    const stored_f32: [5]u32 = res_f32[1];
    try std.testing.expectEqual(@as(u32, 0x3f80_0000), loaded_f32[0]);
    try std.testing.expectEqual(@as(u32, 0x8000_0000), loaded_f32[1]);
    try std.testing.expectEqual(@as(u32, 0x7fc1_2345), loaded_f32[2]);
    for (loaded_f32[3..]) |w| try std.testing.expectEqual(@as(u32, 0x8000_0000), w);
    try std.testing.expectEqual(@as(u32, 0x7fc1_2345), stored_f32[2]);
    try std.testing.expectEqual(@as(u32, @bitCast(@as(f32, 99.0))), stored_f32[3]);
    try std.testing.expectEqual(@as(u64, 0b111), res_f32[2]);
}
