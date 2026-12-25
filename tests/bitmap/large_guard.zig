const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");
const guard = @import("guard_buffer.zig");

const interiors = [_]usize{ 511, 512, 513, 16383, 16384, 16385 };
const tails = [_]usize{ 0, 1, 7 };
const Pattern = enum { zero, one, random, sparse_carry };
const Stats = struct { cases: usize = 0, api_calls: usize = 0 };
const bitmap_sentinel: u8 = 0x5a;

// Deliberately keep three end-bit residues rather than all eight: zero covers
// a complete last byte, and one/seven cover both extremes of tail masking.
// 6 interiors * 8 offsets * 3 tails * 4 patterns * 2 types * 2 edges = 2,304
// cases. Each has disjoint and in-place success; the 1,728 nonzero cases also
// have two count-1 failures, for exactly 8,064 public API calls.
// The three mappings are independent. Moving all three to each edge gives
// every buffer both guard boundaries without an unnecessary 2^3 edge product.
test "compressBitmapInto preserves long bitmap contracts at both protected boundaries" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    var stats: Stats = .{};
    inline for (.{ u32, u64 }) |T| {
        for (interiors) |interior| {
            const fixture = try Fixture(T).init(interior);
            defer fixture.deinit();
            for (0..8) |offset| {
                for (tails) |tail| {
                    for (std.meta.tags(Pattern)) |pattern| {
                        for ([_]guard.Edge{ .first, .last }) |edge| {
                            try fixture.check(offset, tail, pattern, edge, &stats);
                        }
                    }
                }
            }
        }
    }
    try std.testing.expectEqual(@as(usize, 2304), stats.cases);
    try std.testing.expectEqual(@as(usize, 8064), stats.api_calls);
}

fn Fixture(comptime T: type) type {
    return struct {
        const Self = @This();
        const source_sentinel: T = std.math.maxInt(T) / 255 * 0x3d;
        const destination_sentinel: T = std.math.maxInt(T) / 255 * 0xa6;

        bitmap: guard.Buffer(u8),
        source: guard.Buffer(T),
        destination: guard.Buffer(T),
        original: []T,
        expected: []T,
        bitmap_backup: []u8,

        fn init(interior: usize) !Self {
            // Two edge bytes are deliberately outside the requested interior.
            // Max rows are the full window, not the bitmap's byte count: u64
            // storage for the longest case exceeds 1 MiB and spans many pages.
            const bytes = interior + 2;
            const max_rows = bytes * 8;
            const allocator = std.testing.allocator;
            const original = try allocator.alloc(T, max_rows);
            errdefer allocator.free(original);
            const expected = try allocator.alloc(T, max_rows);
            errdefer allocator.free(expected);
            const bitmap_backup = try allocator.alloc(u8, bytes);
            errdefer allocator.free(bitmap_backup);
            // One extra element ensures that the unguarded side always has a
            // sentinel, even if a declared slice would fill complete pages.
            const bitmap = try guard.Buffer(u8).init(bytes + 1);
            errdefer bitmap.deinit();
            const source = try guard.Buffer(T).init(max_rows + 1);
            errdefer source.deinit();
            const destination = try guard.Buffer(T).init(max_rows + 1);
            errdefer destination.deinit();
            for (original, 0..) |*value, i| {
                const mixed = (@as(u64, @intCast(i)) *% 0x9e37_79b9_7f4a_7c15) ^ 0x2d83_ae7b_5c19_4603;
                // Every source cell is initialized, including unselected ones.
                // The odd multiplier gives distinct low 31/63-bit residues in
                // this range; setting the top bit exposes narrowing mistakes.
                value.* = @as(T, @truncate(mixed)) | (@as(T, 1) << (@bitSizeOf(T) - 1));
            }
            return .{
                .bitmap = bitmap,
                .source = source,
                .destination = destination,
                .original = original,
                .expected = expected,
                .bitmap_backup = bitmap_backup,
            };
        }

        fn deinit(self: Self) void {
            self.destination.deinit();
            self.source.deinit();
            self.bitmap.deinit();
            std.testing.allocator.free(self.bitmap_backup);
            std.testing.allocator.free(self.expected);
            std.testing.allocator.free(self.original);
        }

        fn check(self: Self, offset: usize, tail: usize, pattern: Pattern, edge: guard.Edge, stats: *Stats) !void {
            const bytes = self.bitmap_backup.len;
            errdefer std.debug.print("large compressBitmapInto {s}: interior={d} offset={d} tail={d} pattern={s} edge={s}\n", .{
                @typeName(T), bytes - 2, offset, tail, @tagName(pattern), @tagName(edge),
            });
            // Fix the exact physical window first. For tail=0 its last byte is
            // complete, not absent. Changing offset only shortens the logical
            // rows, so ceil((offset + rows) / 8) - 2 is always `interior`.
            const end_bit = (bytes - 1) * 8 + (if (tail == 0) @as(usize, 8) else tail);
            const rows = end_bit - offset;
            try std.testing.expectEqual(bytes, (offset + rows + 7) / 8);
            try std.testing.expectEqual(tail, (offset + rows) % 8);
            const original = self.original[0..rows];
            const src = self.source.slice(edge, rows);
            const bitmap = self.bitmap.slice(edge, bytes);
            @memset(self.source.live, source_sentinel);
            @memcpy(src, original);
            @memset(self.destination.live, destination_sentinel);
            @memset(self.bitmap.live, bitmap_sentinel);
            fillBitmap(bitmap, offset, end_bit, pattern);
            @memcpy(self.bitmap_backup, bitmap);

            // The oracle walks every logical row in order. It uses neither
            // Window nor population counts, SIMD masks, or compression helpers.
            const count = reference(T, original, self.bitmap_backup, offset, self.expected);
            switch (pattern) {
                .zero => try std.testing.expectEqual(@as(usize, 0), count),
                .one => try std.testing.expectEqual(rows, count),
                .random, .sparse_carry => try std.testing.expect(count > 0 and count < rows),
            }
            const expected = self.expected[0..count];
            const dst = if (count == 0)
                self.destination.emptyProtected(edge)
            else
                self.destination.slice(edge, count);
            std.mem.doNotOptimizeAway(src.ptr);
            std.mem.doNotOptimizeAway(bitmap.ptr);
            std.mem.doNotOptimizeAway(dst.ptr);

            if (count != 0) {
                // Place the shortened disjoint slice at the guard itself, not
                // one element short of an already placed exact-success slice.
                const short = self.destination.slice(edge, count - 1);
                stats.api_calls += 1;
                try std.testing.expectError(error.InsufficientCapacity, z.compressBitmapInto(T, src, bitmap, offset, short));
                try std.testing.expect(std.mem.allEqual(T, self.destination.live, destination_sentinel));
                try self.expectOriginal(edge, src, original);
                try self.expectBitmap(edge, bitmap);

                stats.api_calls += 1;
                try std.testing.expectError(error.InsufficientCapacity, z.compressBitmapInto(T, src, bitmap, offset, src[0 .. count - 1]));
                try self.expectOriginal(edge, src, original);
                try self.expectBitmap(edge, bitmap);
                try std.testing.expect(std.mem.allEqual(T, self.destination.live, destination_sentinel));
            }

            stats.api_calls += 1;
            try std.testing.expectEqual(count, try z.compressBitmapInto(T, src, bitmap, offset, dst));
            // Never inspect a guard: an empty dst comparison does not read its
            // inaccessible pointer, and uncovered() returns only writable cells.
            try std.testing.expectEqualSlices(T, expected, dst);
            try std.testing.expect(std.mem.allEqual(T, self.destination.uncovered(edge, count), destination_sentinel));
            try self.expectOriginal(edge, src, original);
            try self.expectBitmap(edge, bitmap);

            stats.api_calls += 1;
            try std.testing.expectEqual(count, try z.compressBitmapInto(T, src, bitmap, offset, src[0..count]));
            try std.testing.expectEqualSlices(T, expected, src[0..count]);
            try std.testing.expectEqualSlices(T, original[count..], src[count..]);
            try std.testing.expect(std.mem.allEqual(T, self.source.uncovered(edge, rows), source_sentinel));
            try self.expectBitmap(edge, bitmap);
            // The independent destination also remains unchanged by this call.
            try std.testing.expectEqualSlices(T, expected, dst);
            try std.testing.expect(std.mem.allEqual(T, self.destination.uncovered(edge, count), destination_sentinel));
            stats.cases += 1;
        }

        fn expectOriginal(self: Self, edge: guard.Edge, src: []const T, original: []const T) !void {
            // Together these checks cover the entire writable source mapping.
            try std.testing.expectEqualSlices(T, original, src);
            try std.testing.expect(std.mem.allEqual(T, self.source.uncovered(edge, src.len), source_sentinel));
        }

        fn expectBitmap(self: Self, edge: guard.Edge, bitmap: []const u8) !void {
            try std.testing.expectEqualSlices(u8, self.bitmap_backup, bitmap);
            try std.testing.expect(std.mem.allEqual(u8, self.bitmap.uncovered(edge, bitmap.len), bitmap_sentinel));
        }
    };
}

fn fillBitmap(bitmap: []u8, offset: usize, end_bit: usize, pattern: Pattern) void {
    switch (pattern) {
        .zero => @memset(bitmap, 0),
        .one => @memset(bitmap, 0xff),
        .random => {
            // Fixed xorshift seed/steps, independent of std.Random algorithms.
            var state: u64 = 0xa076_1d64_78bd_642f;
            for (bitmap) |*byte| {
                state ^= state << 13;
                state ^= state >> 7;
                state ^= state << 17;
                byte.* = @truncate(state >> 32);
            }
        },
        .sparse_carry => {
            @memset(bitmap, 0);
            for (bitmap[1 .. bitmap.len - 1], 0..) |*byte, i| {
                // Two null 128-byte batches, then sparse hits immediately on
                // either side of 32/128/512-byte batch boundaries. Repeating
                // lane bits across the long window also carries the total
                // past 255; the 16,384-byte boundary is crossed without reset.
                if (i < 256) continue;
                byte.* = switch (i % 128) {
                    0, 127 => 0x81,
                    31 => 0x08,
                    32 => 0x04,
                    else => 0,
                };
            }
        },
    }
    // Poison every ignored edge bit with one, including in the zero pattern.
    // Any accidental inclusion must affect the independently computed count.
    for (0..offset) |bit| bitmap[0] |= @as(u8, 1) << @as(u3, @intCast(bit));
    for (end_bit..bitmap.len * 8) |bit| {
        bitmap[bit / 8] |= @as(u8, 1) << @as(u3, @intCast(bit % 8));
    }
}

fn reference(comptime T: type, original: []const T, bitmap: []const u8, offset: usize, expected: []T) usize {
    var count: usize = 0;
    for (original, 0..) |value, i| {
        const bit = offset + i;
        if (bitmap[bit / 8] & (@as(u8, 1) << @as(u3, @intCast(bit % 8))) == 0) continue;
        expected[count] = value;
        count += 1;
    }
    return count;
}

test "compressBitmapInto and expandBitmapInto preserve all 10 element types at protected boundaries" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const narrow_interiors = [_]usize{ 63, 511, 513, 2049 };
    const narrow_offsets = [_]usize{ 0, 1, 3, 7 };
    const narrow_tails = [_]usize{ 0, 1, 7 };
    inline for (.{ u8, i8, u16, i16, u32, i32, f32, u64, i64, f64 }) |T| {
        const Bits = @Int(.unsigned, @bitSizeOf(T));
        const fill_bits: Bits = @truncate(0x3ff0_0000_3f80_9d7b);
        const src_sentinel_bits: Bits = @truncate(0x3fd5_5555_3d3d_3d3d);
        const dst_sentinel_bits: Bits = @truncate(0xbfa6_a6a6_3ea6_a6a6);
        const fill: T = @bitCast(fill_bits);
        const src_sentinel: T = @bitCast(src_sentinel_bits);
        const dst_sentinel: T = @bitCast(dst_sentinel_bits);

        for (narrow_interiors) |interior| {
            const bytes = interior + 2;
            const max_rows = bytes * 8;
            const allocator = std.testing.allocator;
            const original = try allocator.alloc(T, max_rows);
            defer allocator.free(original);
            const expected_comp = try allocator.alloc(T, max_rows);
            defer allocator.free(expected_comp);
            const expected_exp = try allocator.alloc(T, max_rows);
            defer allocator.free(expected_exp);
            const bmp_backup = try allocator.alloc(u8, bytes);
            defer allocator.free(bmp_backup);

            const bmp_buf = try guard.Buffer(u8).init(bytes + 1);
            defer bmp_buf.deinit();
            const src_buf = try guard.Buffer(T).init(max_rows + 1);
            defer src_buf.deinit();
            const dst_buf = try guard.Buffer(T).init(max_rows + 1);
            defer dst_buf.deinit();

            for (original, 0..) |*value, i| {
                const mixed = (@as(u64, @intCast(i)) *% 0x9e37_79b9_7f4a_7c15) ^ 0x2d83_ae7b_5c19_4603;
                const raw = (@as(Bits, @truncate(mixed)) | (@as(Bits, 1) << (@bitSizeOf(T) - 1))) & ~(@as(Bits, 1) << (@bitSizeOf(T) - 2));
                value.* = @bitCast(raw);
            }

            for (narrow_offsets) |offset| {
                for (narrow_tails) |tail| {
                    for (std.meta.tags(Pattern)) |pattern| {
                        for ([_]guard.Edge{ .first, .last }) |edge| {
                            const end_bit = (bytes - 1) * 8 + (if (tail == 0) @as(usize, 8) else tail);
                            const rows = end_bit - offset;
                            const bitmap = bmp_buf.slice(edge, bytes);
                            @memset(bmp_buf.live, bitmap_sentinel);
                            fillBitmap(bitmap, offset, end_bit, pattern);
                            @memcpy(bmp_backup, bitmap);

                            const count = reference(T, original[0..rows], bmp_backup, offset, expected_comp);
                            var exp_in: usize = 0;
                            for (0..rows) |i| {
                                const bit = offset + i;
                                if (bmp_backup[bit / 8] & (@as(u8, 1) << @as(u3, @intCast(bit % 8))) != 0) {
                                    expected_exp[i] = expected_comp[exp_in];
                                    exp_in += 1;
                                } else {
                                    expected_exp[i] = fill;
                                }
                            }

                            // 1) compressBitmapInto disjoint + in-place + InsufficientCapacity
                            const c_src = src_buf.slice(edge, rows);
                            @memset(src_buf.live, src_sentinel);
                            @memcpy(c_src, original[0..rows]);
                            @memset(dst_buf.live, dst_sentinel);
                            const c_dst = if (count == 0) dst_buf.emptyProtected(edge) else dst_buf.slice(edge, count);
                            if (count != 0) {
                                const short = dst_buf.slice(edge, count - 1);
                                try std.testing.expectError(error.InsufficientCapacity, z.compressBitmapInto(T, c_src, bitmap, offset, short));
                                try std.testing.expect(std.mem.allEqual(T, dst_buf.live, dst_sentinel));
                            }
                            try std.testing.expectEqual(count, try z.compressBitmapInto(T, c_src, bitmap, offset, c_dst));
                            try std.testing.expectEqualSlices(T, expected_comp[0..count], c_dst);
                            try std.testing.expect(std.mem.allEqual(T, dst_buf.uncovered(edge, count), dst_sentinel));

                            try std.testing.expectEqual(count, try z.compressBitmapInto(T, c_src, bitmap, offset, c_src[0..count]));
                            try std.testing.expectEqualSlices(T, expected_comp[0..count], c_src[0..count]);
                            try std.testing.expectEqualSlices(T, original[count..rows], c_src[count..]);
                            try std.testing.expect(std.mem.allEqual(T, src_buf.uncovered(edge, rows), src_sentinel));

                            // 2) expandBitmapInto disjoint + in-place + LengthMismatch
                            @memset(src_buf.live, src_sentinel);
                            const e_src = if (count == 0) src_buf.emptyProtected(edge) else src_buf.slice(edge, count);
                            if (count != 0) @memcpy(e_src, expected_comp[0..count]);
                            @memset(dst_buf.live, dst_sentinel);
                            const e_dst = dst_buf.slice(edge, rows);
                            if (count != 0) {
                                try std.testing.expectError(error.LengthMismatch, z.expandBitmapInto(T, e_src[0 .. count - 1], bitmap, offset, e_dst, fill));
                                try std.testing.expect(std.mem.allEqual(T, dst_buf.live, dst_sentinel));
                            }
                            try z.expandBitmapInto(T, e_src, bitmap, offset, e_dst, fill);
                            try std.testing.expectEqualSlices(T, expected_exp[0..rows], e_dst);
                            try std.testing.expect(std.mem.allEqual(T, dst_buf.uncovered(edge, rows), dst_sentinel));

                            @memset(dst_buf.live, dst_sentinel);
                            if (count != 0) @memcpy(e_dst[0..count], expected_comp[0..count]);
                            try z.expandBitmapInto(T, e_dst[0..count], bitmap, offset, e_dst, fill);
                            try std.testing.expectEqualSlices(T, expected_exp[0..rows], e_dst);
                            try std.testing.expect(std.mem.allEqual(T, dst_buf.uncovered(edge, rows), dst_sentinel));
                        }
                    }
                }
            }
        }
    }

    // Also exercise u16 prefetch threshold (>= 262144 words = 32768 interior bytes) at both PROT_NONE edges.
    const pf_bytes: usize = 32770;
    const pf_rows: usize = pf_bytes * 8 - 3;
    const allocator = std.testing.allocator;
    const original = try allocator.alloc(u16, pf_rows);
    defer allocator.free(original);
    const expected = try allocator.alloc(u16, pf_rows);
    defer allocator.free(expected);
    for (original, 0..) |*v, i| v.* = @truncate(i *% 38453 +% 7);
    const bmp_buf = try guard.Buffer(u8).init(pf_bytes + 1);
    defer bmp_buf.deinit();
    const src_buf = try guard.Buffer(u16).init(pf_rows + 1);
    defer src_buf.deinit();
    const dst_buf = try guard.Buffer(u16).init(pf_rows + 1);
    defer dst_buf.deinit();
    for ([_]guard.Edge{ .first, .last }) |edge| {
        const bitmap = bmp_buf.slice(edge, pf_bytes);
        fillBitmap(bitmap, 3, pf_rows + 3, .random);
        const count = reference(u16, original, bitmap, 3, expected);
        const src = src_buf.slice(edge, pf_rows);
        @memcpy(src, original);
        const dst = dst_buf.slice(edge, count);
        try std.testing.expectEqual(count, try z.compressBitmapInto(u16, src, bitmap, 3, dst));
        try std.testing.expectEqualSlices(u16, expected[0..count], dst);
        try std.testing.expectEqual(count, try z.compressBitmapInto(u16, src, bitmap, 3, src[0..count]));
        try std.testing.expectEqualSlices(u16, expected[0..count], src[0..count]);
    }
}
