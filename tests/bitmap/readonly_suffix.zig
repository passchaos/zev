const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");
const guard = @import("guard_buffer.zig");

const extra = 13;
const Pattern = enum { first, last, spread };

// A value comparison cannot detect writing a suffix and then restoring it.
// Keep every byte from dst[count] onward readable but not writable, even though
// dst has n or n+extra capacity. In-place calls must still read this source tail.
test "compressBitmapInto never writes a roomy read-only suffix" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    var calls: usize = 0;
    inline for (.{ u32, u64 }) |T| {
        const page_elements = std.heap.pageSize() / @sizeOf(T);
        const counts = [_]usize{ 0, 1, 3, 4, 7, 8, 9, 31, 32, 33, page_elements - 1, page_elements, page_elements + 1 };
        const fixture = try Fixture(T).init(page_elements);
        defer fixture.deinit();
        for (counts) |count| {
            for (0..8) |offset| {
                for (std.meta.tags(Pattern)) |pattern| {
                    for ([_]guard.Edge{ .first, .last }) |edge| {
                        for ([_]usize{ 0, extra }) |spare| {
                            for ([_]bool{ false, true }) |in_place| {
                                try fixture.check(count, offset, pattern, edge, spare, in_place);
                                calls += 1;
                            }
                        }
                    }
                }
            }
        }
    }
    try std.testing.expectEqual(@as(usize, 4992), calls);
}

fn Fixture(comptime T: type) type {
    return struct {
        const Self = @This();
        const sentinel: T = std.math.maxInt(T) / 255 * 0xa6;
        source: guard.Buffer(T),
        destination: guard.Buffer(T),
        bitmap: guard.Buffer(u8),
        original: []T,
        expected: []T,
        saved_bitmap: []u8,
        boundary: usize,

        fn init(page_elements: usize) !Self {
            const max_rows = (page_elements + 1) * 2 + 33;
            const source = try guard.Buffer(T).init(max_rows + 1);
            errdefer source.deinit();
            const destination = try guard.Buffer(T).init(2 * page_elements + max_rows + extra + 1);
            errdefer destination.deinit();
            const bitmap = try guard.Buffer(u8).init((max_rows + 14) / 8 + 1);
            errdefer bitmap.deinit();
            const original = try std.testing.allocator.alloc(T, max_rows);
            errdefer std.testing.allocator.free(original);
            const expected = try std.testing.allocator.alloc(T, destination.live.len);
            errdefer std.testing.allocator.free(expected);
            const saved_bitmap = try std.testing.allocator.alloc(u8, (max_rows + 14) / 8);
            for (original, 0..) |*value, i| {
                const bits = @as(u64, @intCast(i)) *% 0x91e3_4f25_b387_a419 +% 0x9234_abcd_8765_4321;
                value.* = @truncate(bits);
            }
            return .{ .source = source, .destination = destination, .bitmap = bitmap, .original = original, .expected = expected, .saved_bitmap = saved_bitmap, .boundary = 2 * page_elements };
        }

        fn deinit(self: Self) void {
            std.testing.allocator.free(self.saved_bitmap);
            std.testing.allocator.free(self.expected);
            std.testing.allocator.free(self.original);
            self.bitmap.deinit();
            self.destination.deinit();
            self.source.deinit();
        }

        fn check(self: Self, count: usize, offset: usize, pattern: Pattern, edge: guard.Edge, spare: usize, in_place: bool) !void {
            errdefer std.debug.print("read-only compressBitmapInto {s}: count={d} offset={d} pattern={s} edge={s} spare={d} inplace={}\n", .{
                @typeName(T), count, offset, @tagName(pattern), @tagName(edge), spare, in_place,
            });
            const rows = @max(65, count * 2 + 33);
            const bytes = (offset + rows + 7) / 8;
            const bitmap = self.bitmap.slice(edge, bytes);
            @memset(self.bitmap.live, 0x5a);
            // Ignored head/tail bits are one, including for empty output.
            @memset(bitmap, 0xff);
            for (0..rows) |i| {
                const selected = switch (pattern) {
                    .first => i < count,
                    .last => rows - i <= count,
                    .spread => (i + 1) * count / rows != i * count / rows,
                };
                const bit = offset + i;
                if (!selected) bitmap[bit / 8] &= ~(@as(u8, 1) << @as(u3, @truncate(bit)));
            }
            @memcpy(self.saved_bitmap[0..bytes], bitmap);
            @memset(self.source.live, sentinel);
            const separate_src = self.source.slice(edge, rows);
            @memcpy(separate_src, self.original[0..rows]);
            @memset(self.destination.live, sentinel);
            const start = self.boundary - count;
            const dst = self.destination.live[start..][0 .. rows + spare];
            if (in_place) @memcpy(dst[0..rows], self.original[0..rows]);
            @memcpy(self.expected, self.destination.live);
            // Independent row-by-row oracle: no Window/population/SIMD helper.
            var output: usize = 0;
            for (self.original[0..rows], 0..) |value, i| {
                const bit = offset + i;
                if (bitmap[bit / 8] & (@as(u8, 1) << @as(u3, @truncate(bit))) == 0) continue;
                self.expected[start + output] = value;
                output += 1;
            }
            try std.testing.expectEqual(count, output);
            const src: []const T = if (in_place) dst[0..rows] else separate_src;
            std.mem.doNotOptimizeAway(src.ptr);
            std.mem.doNotOptimizeAway(dst.ptr);
            std.mem.doNotOptimizeAway(bitmap.ptr);
            // The boundary is page-aligned, never alignCast the placed dst.
            const suffix = std.mem.sliceAsBytes(self.destination.live[self.boundary..]);
            try protect(suffix, false);
            defer protect(suffix, true) catch @panic("cannot restore test mapping");
            try std.testing.expectEqual(count, try z.compressBitmapInto(T, src, bitmap, offset, dst));
            try std.testing.expectEqualSlices(T, self.expected, self.destination.live);
            try std.testing.expectEqualSlices(T, self.original[0..rows], separate_src);
            try std.testing.expect(std.mem.allEqual(T, self.source.uncovered(edge, rows), sentinel));
            try std.testing.expectEqualSlices(u8, self.saved_bitmap[0..bytes], bitmap);
            try std.testing.expect(std.mem.allEqual(u8, self.bitmap.uncovered(edge, bytes), 0x5a));
        }
    };
}

test "compressBitmapInto never writes a roomy read-only suffix across all remaining element types" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    inline for (.{ u8, i8, u16, i16, i32, f32, i64, f64 }) |T| {
        const Bits = @Int(.unsigned, @bitSizeOf(T));
        const page_elements = std.heap.pageSize() / @sizeOf(T);
        const counts = [_]usize{ 0, 1, 3, 7, 8, 9, 31, 32, 33, 63, 64, 65, page_elements - 1, page_elements, page_elements + 1 };
        const max_rows = (page_elements + 1) * 2 + 65;
        const source = try guard.Buffer(T).init(max_rows + 1);
        defer source.deinit();
        const destination = try guard.Buffer(T).init(2 * page_elements + max_rows + extra + 1);
        defer destination.deinit();
        const bitmap_buf = try guard.Buffer(u8).init((max_rows + 14) / 8 + 1);
        defer bitmap_buf.deinit();
        const original = try std.testing.allocator.alloc(T, max_rows);
        defer std.testing.allocator.free(original);
        const expected = try std.testing.allocator.alloc(T, destination.live.len);
        defer std.testing.allocator.free(expected);
        const sentinel: T = @bitCast(@as(Bits, @truncate(0x3ea6_a6a6_3ea6_a6a6)));
        for (original, 0..) |*v, i| {
            const bits = @as(u64, @intCast(i)) *% 0x91e3_4f25_b387_a419 +% 0x9234_abcd_8765_4321;
            const raw = @as(Bits, @truncate(bits)) & ~(@as(Bits, 1) << (@bitSizeOf(T) - 2));
            v.* = @bitCast(raw);
        }
        const boundary = 2 * page_elements;
        for (counts) |count| {
            for ([_]usize{ 0, 1, 3, 7 }) |offset| {
                for (std.meta.tags(Pattern)) |pattern| {
                    for ([_]guard.Edge{ .first, .last }) |edge| {
                        for ([_]usize{ 0, extra }) |spare| {
                            for ([_]bool{ false, true }) |in_place| {
                                const rows = @max(65, count * 2 + 33);
                                const bytes = (offset + rows + 7) / 8;
                                const bitmap = bitmap_buf.slice(edge, bytes);
                                @memset(bitmap_buf.live, 0x5a);
                                @memset(bitmap, 0xff);
                                for (0..rows) |i| {
                                    const selected = switch (pattern) {
                                        .first => i < count,
                                        .last => rows - i <= count,
                                        .spread => (i + 1) * count / rows != i * count / rows,
                                    };
                                    const bit = offset + i;
                                    if (!selected) bitmap[bit / 8] &= ~(@as(u8, 1) << @as(u3, @truncate(bit)));
                                }
                                @memset(source.live, sentinel);
                                const sep_src = source.slice(edge, rows);
                                @memcpy(sep_src, original[0..rows]);
                                @memset(destination.live, sentinel);
                                const start = boundary - count;
                                const dst = destination.live[start..][0 .. rows + spare];
                                if (in_place) @memcpy(dst[0..rows], original[0..rows]);
                                @memcpy(expected, destination.live);
                                var out: usize = 0;
                                for (original[0..rows], 0..) |v, i| {
                                    const bit = offset + i;
                                    if (bitmap[bit / 8] & (@as(u8, 1) << @as(u3, @truncate(bit))) == 0) continue;
                                    expected[start + out] = v;
                                    out += 1;
                                }
                                try std.testing.expectEqual(count, out);
                                const src: []const T = if (in_place) dst[0..rows] else sep_src;
                                const suffix = std.mem.sliceAsBytes(destination.live[boundary..]);
                                try protect(suffix, false);
                                defer protect(suffix, true) catch @panic("cannot restore test mapping");
                                try std.testing.expectEqual(count, try z.compressBitmapInto(T, src, bitmap, offset, dst));
                                try std.testing.expectEqualSlices(T, expected, destination.live);
                            }
                        }
                    }
                }
            }
        }
    }
}

fn protect(bytes: []u8, writable: bool) !void {
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(bytes.ptr)), bytes.len, .{ .READ = true, .WRITE = writable }));
}
