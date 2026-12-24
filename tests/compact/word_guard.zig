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

fn masks16() [324]u16 {
    var out: [324]u16 = undefined;
    var idx: usize = 0;
    // All 9 x 9 (lo_count, hi_count) combinations with varied rotations.
    for (0..9) |lo_c| {
        const lo_base: u8 = @truncate((@as(u16, 1) << @intCast(lo_c)) - 1);
        for (0..9) |hi_c| {
            const hi_base: u8 = @truncate((@as(u16, 1) << @intCast(hi_c)) - 1);
            const lo = std.math.rotl(u8, lo_base, lo_c + 3 * hi_c);
            const hi = std.math.rotl(u8, hi_base, 2 * lo_c + hi_c);
            out[idx] = @as(u16, lo) | (@as(u16, hi) << 8);
            idx += 1;
        }
    }
    // All 15 * 16 = 240 rotated contiguous runs of lengths 1..15.
    for (1..16) |count| {
        const low: u16 = (@as(u16, 1) << @intCast(count)) - 1;
        for (0..16) |start| {
            out[idx] = std.math.rotl(u16, low, start);
            idx += 1;
        }
    }
    // Edge masks: alternating and boundary bits.
    for ([_]u16{ 0x5555, 0xaaaa, 0x8001 }) |m| {
        out[idx] = m;
        idx += 1;
    }
    std.debug.assert(idx == out.len);
    return out;
}

fn checkReadonlySuffix(comptime T: type, comptime lanes: usize) !void {
    const sentinel: u16 = 0xa6a6;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, 4 * page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const live = mapping[page..][0 .. 2 * page];
    try protect(live, true, true);
    const words: []u16 = @ptrCast(@alignCast(live));
    const boundary = page / @sizeOf(u16);
    @memset(words, sentinel);
    try protect(live[page..], true, false);

    var src_storage: [lanes + 4]T align(32) = @splat(0);
    var pred_storage: [lanes + 4]T align(32) = @splat(0);
    const src = src_storage[1..][0..lanes];
    const pred = pred_storage[3..][0..lanes];
    for (src, 0..) |*v, i| v.* = @bitCast(@as(u16, @truncate(0x8000 +% i *% 0x1237)));

    const list16 = masks16();
    const total: usize = if (lanes == 8) 256 else list16.len;
    for (0..total) |idx| {
        const low: u16 = if (lanes == 8) @intCast(idx) else list16[idx];
        var expected: [lanes]u16 = @splat(0);
        var count: usize = 0;
        for (src, pred, 0..) |val, *cond, lane| {
            const active = (low & (@as(u16, 1) << @intCast(lane))) != 0;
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
                try std.testing.expectEqualSlices(u16, expected[0..count], words[start..boundary]);
                try std.testing.expect(std.mem.allEqual(u16, words[0..start], sentinel));
                try std.testing.expect(std.mem.allEqual(u16, words[boundary..], sentinel));
            }
        }
    }
}

test "compressStore never writes a roomy read-only 16-bit suffix" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    inline for (.{ u16, i16 }) |T| inline for (.{ 8, 16 }) |lanes| {
        try checkReadonlySuffix(T, lanes);
    };
}

test "compressStore writes only its exact 16-bit prefix at PROT_NONE boundaries" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const live = mapping[page..][0..page];
    try protect(live, true, true);
    const words: []u16 = @ptrCast(@alignCast(mapping));
    const page_words = page / @sizeOf(u16);
    const sentinel: u16 = 0x5a5a;
    const list16 = masks16();

    inline for (.{ u16, i16 }) |T| inline for (.{ 8, 16 }) |lanes| {
        var src: [lanes]T = undefined;
        var pred: [lanes]T = undefined;
        for (&src, 0..) |*v, i| v.* = @bitCast(@as(u16, @truncate(0x9001 +% i *% 0x1113)));
        const total: usize = if (lanes == 8) 256 else list16.len;
        for (0..total) |idx| {
            const low: u16 = if (lanes == 8) @intCast(idx) else list16[idx];
            var expected: [lanes]u16 = @splat(0);
            var count: usize = 0;
            for (src, &pred, 0..) |val, *cond, lane| {
                const active = (low & (@as(u16, 1) << @intCast(lane))) != 0;
                cond.* = if (active) 1 else 0;
                if (!active) continue;
                expected[count] = @bitCast(val);
                count += 1;
            }
            inline for (.{ Entry.bits, Entry.predicate }) |entry| {
                // End-of-page boundary (PROT_NONE immediately after dst[0..count]).
                const end_start = 2 * page_words - count;
                words[end_start - 1] = sentinel;
                @memset(words[end_start .. 2 * page_words], sentinel);
                const dst_end: []T = @ptrCast(words[end_start .. 2 * page_words]);
                try std.testing.expectEqual(count, RuntimeStore(T, lanes).run(entry, dst_end, &src, &pred, low));
                try std.testing.expectEqualSlices(u16, expected[0..count], words[end_start .. 2 * page_words]);
                try std.testing.expectEqual(sentinel, words[end_start - 1]);

                // Start-of-page boundary (PROT_NONE immediately before dst[0]).
                words[page_words + count] = sentinel;
                @memset(words[page_words .. page_words + count], sentinel);
                const dst_start: []T = @ptrCast(words[page_words .. page_words + count]);
                try std.testing.expectEqual(count, RuntimeStore(T, lanes).run(entry, dst_start, &src, &pred, low));
                try std.testing.expectEqualSlices(u16, expected[0..count], words[page_words .. page_words + count]);
                try std.testing.expectEqual(sentinel, words[page_words + count]);
            }
        }
        // Empty mask must never dereference dst.ptr, even into a PROT_NONE page.
        @memset(&pred, 0);
        const inaccessible: []T = @ptrCast(words[2 * page_words ..][0..lanes]);
        inline for (.{ Entry.bits, Entry.predicate }) |entry| {
            try std.testing.expectEqual(@as(usize, 0), RuntimeStore(T, lanes).run(entry, inaccessible, &src, &pred, 0));
        }
    };
}

test "expandLoad reads only its exact 16-bit prefix at PROT_NONE boundaries and page-edge offsets" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const live = mapping[page..][0..page];
    try protect(live, true, true);
    const words: []u16 = @ptrCast(@alignCast(mapping));
    const page_words = page / @sizeOf(u16);
    const list16 = masks16();

    inline for (.{ u16, i16 }) |T| inline for (.{ 8, 16 }) |lanes| {
        const fills = [_]T{ 0, @bitCast(@as(u16, 0x5a3c)), @bitCast(@as(u16, 0x8000)) };
        var dense: [lanes]u16 = undefined;
        for (&dense, 0..) |*v, i| v.* = @truncate(0x8001 +% i *% 0x1357);
        var pred: [lanes]T = undefined;
        const total: usize = if (lanes == 8) 256 else list16.len;
        for (0..total) |idx| {
            const low: u16 = if (lanes == 8) @intCast(idx) else list16[idx];
            const fill = fills[idx % fills.len];
            const fill_bits: u16 = @bitCast(fill);
            var expected: [lanes]u16 = @splat(fill_bits);
            var count: usize = 0;
            for (&pred, 0..) |*cond, lane| {
                const active = (low & (@as(u16, 1) << @intCast(lane))) != 0;
                cond.* = if (active) 1 else 0;
                if (!active) continue;
                expected[lane] = dense[count];
                count += 1;
            }
            const first_words = words[page_words..][0..count];
            const last_words = words[2 * page_words - count ..][0..count];
            @memcpy(first_words, dense[0..count]);
            @memcpy(last_words, dense[0..count]);
            // Also test just inside and just across the 16-byte page-edge threshold
            // (e.g., page_end - 8 words = exact VPMASKMOVD threshold, page_end - 9 words).
            const near_offsets = [_]usize{
                page_words,
                2 * page_words - count,
                if (count <= 8) 2 * page_words - 8 else 2 * page_words - count,
                if (count <= 9) 2 * page_words - 9 else 2 * page_words - count,
            };
            inline for (.{ Entry.bits, Entry.predicate }) |entry| {
                for (near_offsets) |off| {
                    @memcpy(words[off..][0..count], dense[0..count]);
                    const src: []const T = @ptrCast(words[off..][0..count]);
                    const actual: [lanes]u16 = @bitCast(RuntimeExpandLoad(T, lanes).run(entry, src, &pred, low, fill));
                    try std.testing.expectEqualSlices(u16, &expected, &actual);
                }
                // Declared suffix extends into PROT_NONE page; empty mask makes it completely unreadable.
                @memcpy(words[2 * page_words - count ..][0..count], dense[0..count]);
                const prot_suffix: []const T = @ptrCast(words[2 * page_words - count ..][0..lanes]);
                const actual_s: [lanes]u16 = @bitCast(RuntimeExpandLoad(T, lanes).run(entry, prot_suffix, &pred, low, fill));
                try std.testing.expectEqualSlices(u16, &expected, &actual_s);
            }
        }
        // Empty mask must never dereference src.ptr, even inside a PROT_NONE page.
        @memset(&pred, 0);
        const inaccessible: []const T = @ptrCast(words[2 * page_words ..][0..lanes]);
        for (fills) |fill| {
            const want: [lanes]u16 = @splat(@bitCast(fill));
            inline for (.{ Entry.bits, Entry.predicate }) |entry| {
                const actual: [lanes]u16 = @bitCast(RuntimeExpandLoad(T, lanes).run(entry, inaccessible, &pred, 0, fill));
                try std.testing.expectEqualSlices(u16, &want, &actual);
            }
        }
    };
}
