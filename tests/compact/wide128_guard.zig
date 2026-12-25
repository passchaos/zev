const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

const Entry = enum { bits, predicate };

fn protect(bytes: []u8, read: bool, write: bool) !void {
    try std.testing.expectEqual(
        @as(c_int, 0),
        std.c.mprotect(@ptrCast(@alignCast(bytes.ptr)), bytes.len, .{ .READ = read, .WRITE = write }),
    );
}

fn RuntimeStore(comptime T: type, comptime lanes: usize) type {
    const D = z.Block(T, .{ .fixed = lanes });
    return struct {
        noinline fn run(comptime entry: Entry, dst: []T, src: []const T, predicate: []const T, bits: u64) usize {
            const mask = switch (entry) {
                .bits => D.Mask.fromBits(bits),
                .predicate => D.ne(D.load(predicate), D.splat(0)),
            };
            return D.compressStore(dst, mask, D.load(src));
        }
    };
}

fn RuntimeExpandLoad(comptime T: type, comptime lanes: usize) type {
    const D = z.Block(T, .{ .fixed = lanes });
    return struct {
        noinline fn run(comptime entry: Entry, src: []const T, predicate: []const T, bits: u64, fill: T) [lanes]T {
            const mask = switch (entry) {
                .bits => D.Mask.fromBits(bits),
                .predicate => D.ne(D.load(predicate), D.splat(0)),
            };
            return D.expandLoad(src, mask, fill);
        }
    };
}

fn bitPayloads(comptime T: type) [8]@Int(.unsigned, @bitSizeOf(T)) {
    return if (@sizeOf(T) == 4)
        .{ 0x8000_0000, 0x7fc1_2345, 0xffc0_0123, 0, 0xffff_ffff, 0x7f80_0000, 0xff80_0000, 0x7f80_0001 }
    else
        .{ 0x8000_0000_0000_0000, 0x7ff8_1234_5678_9abc, 0xfff8_00ab_cdef_0123, 0, 0xffff_ffff_ffff_ffff, 0x7ff0_0000_0000_0000, 0xfff0_0000_0000_0000, 0x7ff0_0000_0000_0001 };
}

fn checkReadonlySuffix(comptime T: type) !void {
    const U = @Int(.unsigned, @bitSizeOf(T));
    const lanes = 16 / @sizeOf(T);
    const sentinel: U = std.math.maxInt(U) / 255 * 0xa6;
    const payloads = bitPayloads(T);

    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, 4 * page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const live = mapping[page..][0 .. 2 * page];
    try protect(live, true, true);
    const words: []U = @ptrCast(@alignCast(live));
    const boundary = page / @sizeOf(T);
    @memset(words, sentinel);
    try protect(live[page..], true, false);

    var src_storage: [lanes + 4]T align(32) = @splat(0);
    var pred_storage: [lanes + 4]T align(32) = @splat(0);
    const src = src_storage[1..][0..lanes];
    const pred = pred_storage[3..][0..lanes];

    for (0..2) |bank| {
        for (src, 0..) |*v, lane| v.* = @bitCast(payloads[(lane + 4 * bank) % payloads.len]);
        for (0..(@as(usize, 1) << lanes)) |low| {
            var expected: [lanes]U = @splat(0);
            var count: usize = 0;
            for (src, pred, 0..) |val, *cond, lane| {
                const active = (low & (@as(usize, 1) << @intCast(lane))) != 0;
                cond.* = if (active) 1 else 0;
                if (!active) continue;
                expected[count] = @bitCast(val);
                count += 1;
            }
            var bits: u64 = @as(u64, low) | ~((@as(u64, 1) << lanes) - 1);
            std.mem.doNotOptimizeAway(&bits);
            std.mem.doNotOptimizeAway(&src_storage);
            std.mem.doNotOptimizeAway(&pred_storage);

            inline for (.{ Entry.bits, Entry.predicate }) |entry| {
                for ([_]usize{ count, count + 1, lanes + 3 }) |capacity| {
                    @memset(words[0..boundary], sentinel);
                    const start = boundary - count;
                    const dst: []T = @ptrCast(words[start..][0..capacity]);
                    const written = RuntimeStore(T, lanes).run(entry, dst, src, pred, bits);
                    try std.testing.expectEqual(count, written);
                    try std.testing.expectEqualSlices(U, expected[0..count], words[start..boundary]);
                    try std.testing.expect(std.mem.allEqual(U, words[0..start], sentinel));
                    try std.testing.expect(std.mem.allEqual(U, words[boundary..], sentinel));
                }
            }
        }
    }
}

test "compressStore never writes a roomy read-only 128-bit dword or qword suffix" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    inline for (.{ u32, i32, f32, u64, i64, f64 }) |T| try checkReadonlySuffix(T);
}

test "compressStore writes only its exact 128-bit dword or qword prefix at PROT_NONE boundaries" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const live = mapping[page..][0..page];
    try protect(live, true, true);

    inline for (.{ u32, i32, f32, u64, i64, f64 }) |T| {
        const U = @Int(.unsigned, @bitSizeOf(T));
        const lanes = 16 / @sizeOf(T);
        const words: []U = @ptrCast(@alignCast(mapping));
        const page_words = page / @sizeOf(T);
        const sentinel: U = std.math.maxInt(U) / 255 * 0x5a;
        const payloads = bitPayloads(T);

        var src: [lanes]T = undefined;
        var pred: [lanes]T = undefined;
        for (&src, 0..) |*v, lane| v.* = @bitCast(payloads[lane]);

        for (0..(@as(usize, 1) << lanes)) |low| {
            var expected: [lanes]U = @splat(0);
            var count: usize = 0;
            for (src, &pred, 0..) |val, *cond, lane| {
                const active = (low & (@as(usize, 1) << @intCast(lane))) != 0;
                cond.* = if (active) 1 else 0;
                if (!active) continue;
                expected[count] = @bitCast(val);
                count += 1;
            }
            inline for (.{ Entry.bits, Entry.predicate }) |entry| {
                // Trailing PROT_NONE boundary immediately after dst[0..count].
                const end_start = 2 * page_words - count;
                words[end_start - 1] = sentinel;
                @memset(words[end_start .. 2 * page_words], sentinel);
                const dst_end: []T = @ptrCast(words[end_start .. 2 * page_words]);
                try std.testing.expectEqual(count, RuntimeStore(T, lanes).run(entry, dst_end, &src, &pred, low));
                try std.testing.expectEqualSlices(U, expected[0..count], words[end_start .. 2 * page_words]);
                try std.testing.expectEqual(sentinel, words[end_start - 1]);

                // Leading PROT_NONE boundary immediately before dst[0].
                words[page_words + count] = sentinel;
                @memset(words[page_words .. page_words + count], sentinel);
                const dst_start: []T = @ptrCast(words[page_words .. page_words + count]);
                try std.testing.expectEqual(count, RuntimeStore(T, lanes).run(entry, dst_start, &src, &pred, low));
                try std.testing.expectEqualSlices(U, expected[0..count], words[page_words .. page_words + count]);
                try std.testing.expectEqual(sentinel, words[page_words + count]);
            }
        }
        // Empty mask must work on both a PROT_NONE slice and an empty slice.
        @memset(&pred, 0);
        const inaccessible: []T = @ptrCast(words[2 * page_words ..][0..lanes]);
        const empty_slice: []T = &.{};
        inline for (.{ Entry.bits, Entry.predicate }) |entry| {
            try std.testing.expectEqual(@as(usize, 0), RuntimeStore(T, lanes).run(entry, inaccessible, &src, &pred, 0));
            try std.testing.expectEqual(@as(usize, 0), RuntimeStore(T, lanes).run(entry, empty_slice, &src, &pred, 0));
        }
    }
}

test "expandLoad reads only its exact 128-bit dword or qword prefix at PROT_NONE boundaries" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const live = mapping[page..][0..page];
    try protect(live, true, true);

    inline for (.{ u32, i32, f32, u64, i64, f64 }) |T| {
        const U = @Int(.unsigned, @bitSizeOf(T));
        const lanes = 16 / @sizeOf(T);
        const words: []U = @ptrCast(@alignCast(mapping));
        const page_words = page / @sizeOf(T);
        const payloads = bitPayloads(T);

        const fills = [_]T{
            @bitCast(@as(U, 0)),
            @bitCast(payloads[0]),
            @bitCast(payloads[1]),
            @bitCast(payloads[2]),
        };
        var dense: [lanes]U = undefined;
        for (&dense, 0..) |*v, i| v.* = payloads[(i + 4) % payloads.len];
        var pred: [lanes]T = undefined;

        for (0..(@as(usize, 1) << lanes)) |low| {
            const fill = fills[low % fills.len];
            const fill_bits: U = @bitCast(fill);
            var expected: [lanes]U = @splat(fill_bits);
            var count: usize = 0;
            for (&pred, 0..) |*cond, lane| {
                const active = (low & (@as(usize, 1) << @intCast(lane))) != 0;
                cond.* = if (active) 1 else 0;
                if (!active) continue;
                expected[lane] = dense[count];
                count += 1;
            }
            const near_offsets = [_]usize{
                page_words,
                2 * page_words - count,
                2 * page_words - lanes,
                2 * page_words - lanes - 1,
            };
            inline for (.{ Entry.bits, Entry.predicate }) |entry| {
                for (near_offsets) |off| {
                    @memcpy(words[off..][0..count], dense[0..count]);
                    const src: []const T = @ptrCast(words[off..][0..count]);
                    const actual: [lanes]U = @bitCast(RuntimeExpandLoad(T, lanes).run(entry, src, &pred, low, fill));
                    try std.testing.expectEqualSlices(U, &expected, &actual);
                }
                @memcpy(words[2 * page_words - count ..][0..count], dense[0..count]);
                const prot_suffix: []const T = @ptrCast(words[2 * page_words - count ..][0..lanes]);
                const actual_s: [lanes]U = @bitCast(RuntimeExpandLoad(T, lanes).run(entry, prot_suffix, &pred, low, fill));
                try std.testing.expectEqualSlices(U, &expected, &actual_s);
            }
        }
        // Empty mask must never dereference src.ptr, even inside PROT_NONE or empty slice.
        @memset(&pred, 0);
        const inaccessible: []const T = @ptrCast(words[2 * page_words ..][0..lanes]);
        const empty_slice: []const T = &.{};
        for (fills) |fill| {
            const want: [lanes]U = @splat(@bitCast(fill));
            inline for (.{ Entry.bits, Entry.predicate }) |entry| {
                const a1: [lanes]U = @bitCast(RuntimeExpandLoad(T, lanes).run(entry, inaccessible, &pred, 0, fill));
                const a2: [lanes]U = @bitCast(RuntimeExpandLoad(T, lanes).run(entry, empty_slice, &pred, 0, fill));
                try std.testing.expectEqualSlices(U, &want, &a1);
                try std.testing.expectEqualSlices(U, &want, &a2);
            }
        }
    }
}
