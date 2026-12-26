const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

// Keep independent memory contracts separate from the short SIMD guard matrix.
test {
    _ = @import("bitmap/large_guard.zig");
    _ = @import("bitmap/readonly_suffix.zig");
    _ = @import("compact/filter_wide_guard.zig");
    _ = @import("compact/network_guard.zig");
    _ = @import("compact/readonly_suffix.zig");
    _ = @import("compact/sse42_guard.zig");
    _ = @import("compact/wide128_guard.zig");
    _ = @import("compact/word_guard.zig");
    _ = @import("count_wide_guard_pages.zig");
    _ = @import("find_guard_pages.zig");
    _ = @import("gather_guard_pages.zig");
    _ = @import("interleaved_guard_pages.zig");
    _ = @import("map_zip_guard_pages.zig");
    _ = @import("tail_guard_pages.zig");
    _ = @import("wrapping_same_guard_pages.zig");
}

fn starts(comptime D: type, x: D.V) D.Mask {
    return D.ne(x & D.splat(0xc0), D.splat(0x80));
}
fn identity(comptime D: type, x: D.V) D.V {
    return x;
}

fn countNonzeroGreaterThan90(comptime D: type, value: D.V) D.Mask {
    if (D.eq(value, D.splat(0)).any()) @panic("countIf predicate received a zero byte");
    return D.gt(value, D.splat(90));
}

fn expectCountIfBytes(comptime T: type, src: []const T) !void {
    var expected: usize = 0;
    for (src) |value| {
        if (value > 90) expected += 1;
    }
    std.mem.doNotOptimizeAway(src.ptr);
    try std.testing.expectEqual(expected, z.countIf(T, src, countNonzeroGreaterThan90));
}

test "countIf evaluates u8 and i8 predicates across every short tail at protected pages" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const middle = mapping[page..][0..page];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(middle.ptr)), page, .{ .READ = true, .WRITE = true }));

    // Include the comparison threshold and the signedness boundary without zero fill bytes.
    const pattern = [_]u8{ 1, 90, 91, 127, 128, 255, 29 };
    inline for (.{ u8, i8 }) |T| {
        const live = std.mem.bytesAsSlice(T, middle);
        const hit: T = if (T == u8) 243 else 97;
        const miss: T = if (T == i8) -81 else 81;
        try expectCountIfBytes(T, std.mem.bytesAsSlice(T, mapping[0..0]));
        for (0..130) |len| {
            for ([_][]T{ live[0..len], live[live.len - len ..] }) |src| {
                for (src, 0..) |*value, i| value.* = @bitCast(pattern[(i * 3 + i / 8) % pattern.len]);
                try expectCountIfBytes(T, src);
                if (len > 65) continue;

                // One hit at every position catches a dropped or repeated lane, including the last.
                @memset(src, miss);
                for (src) |*value| {
                    value.* = hit;
                    try expectCountIfBytes(T, src);
                    value.* = miss;
                }
            }
        }
    }
}

test "countIf preserves byte counts across accumulation batches at protected pages" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const lanes = 32;
    const counter_limit = 255 * lanes;
    const boundaries = [_]usize{ 128, 192, 256, 288, 320, 384, 512, 640, 768, 896, 1024, counter_limit, counter_limit + lanes, 4 * counter_limit, 32 * 1024, 64 * 1024 + 37 };
    const page = std.heap.pageSize();
    const live_len = std.mem.alignForward(usize, boundaries[boundaries.len - 1] + 1, page);
    const mapping = try std.posix.mmap(null, live_len + page * 2, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const middle = mapping[page..][0..live_len];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(middle.ptr)), live_len, .{ .READ = true, .WRITE = true }));

    inline for (.{ u8, i8 }) |T| {
        const live = std.mem.bytesAsSlice(T, middle);
        const hit: T = if (T == u8) 251 else 109;
        const miss: T = if (T == i8) -117 else 61;
        for (boundaries) |boundary| {
            for ([_]usize{ boundary - 1, boundary, boundary + 1 }) |len| {
                for ([_][]T{ live[0..len], live[live.len - len ..] }) |src| {
                    @memset(src, hit);
                    try expectCountIfBytes(T, src);
                    @memset(src, miss);
                    try expectCountIfBytes(T, src);

                    // A single match exposes overlapping or missing lanes at either page edge.
                    const short_middle = len > 4 * lanes and len <= 10 * lanes;
                    const full_batches = len >= 384 and len < 1024 and len % (4 * lanes) == 0;
                    if (short_middle or full_batches) {
                        for (src) |*value| {
                            value.* = hit;
                            std.mem.doNotOptimizeAway(src.ptr);
                            try std.testing.expectEqual(@as(usize, 1), z.countIf(T, src, countNonzeroGreaterThan90));
                            value.* = miss;
                        }
                    }

                    // Four different hit rates, with a rotating set of matching lanes per block.
                    const hits = [_]usize{ 32, 19, 7, 0 };
                    for (src, 0..) |*value, i| {
                        const block = i / lanes;
                        const lane = (i % lanes + block / hits.len) % lanes;
                        value.* = if (lane < hits[block % hits.len]) hit else miss;
                    }
                    try expectCountIfBytes(T, src);
                }
            }
        }
    }
}

test "countIf covers every medium starting alignment and final length" {
    const last_length = 1024;
    const offsets = 32;
    inline for (.{ u8, i8 }) |T| {
        var data: [last_length + 3 * offsets - 1]T align(32) = undefined;
        for (0..offsets) |start| {
            // Zero outside the current slice makes an extra predicate lane observable.
            @memset(&data, 0);
            const live = data[offsets + start ..][0..last_length];
            var expected: usize = 0;
            for (live, 1..) |*value, len| {
                const i = start + len - 1;
                const byte: u8 = @intCast(1 + (i * 73 + i / 7 + i / 31) % 255);
                value.* = @bitCast(byte);
                expected += @intFromBool(value.* > 90);
                if (len < 129) continue;
                std.mem.doNotOptimizeAway(live.ptr);
                try std.testing.expectEqual(expected, z.countIf(T, live[0..len], countNonzeroGreaterThan90));
            }
        }
    }
}

test "integer extrema read only the declared slice at protected pages" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const middle = mapping[page..][0..page];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(middle.ptr)), page, .{ .READ = true, .WRITE = true }));
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64 }) |T| {
        // Zero-length slice pointing directly into PROT_NONE must return null without faulting.
        const guard_empty: []const T = @as([*]const T, @ptrCast(@alignCast(mapping.ptr)))[0..0];
        try std.testing.expect(z.minMaxInt(T, guard_empty) == null);

        const live: []T = @ptrCast(@alignCast(middle));
        for (0..136) |len| {
            // Test both leading-edge and trailing-edge slices, plus unaligned offset=1 near edges.
            const max_off = @min(@as(usize, 4), live.len - len);
            for (0..max_off) |off| {
                if (off != 0 and off != 1 and len > 65) continue;
                for ([_][]T{ live[off..][0..len], live[live.len - len - off ..][0..len] }) |src| {
                    if (len == 0) {
                        try std.testing.expect(z.minMaxInt(T, src) == null);
                        continue;
                    }
                    const U = @Int(.unsigned, @bitSizeOf(T));
                    const mid_val: T = if (@typeInfo(T).int.signedness == .signed)
                        0
                    else
                        @bitCast(@as(U, 1) << (@bitSizeOf(T) - 1));
                    @memset(src, mid_val);
                    src[0] = std.math.minInt(T);
                    src[src.len - 1] = std.math.maxInt(T);
                    std.mem.doNotOptimizeAway(src.ptr);
                    const value = z.minMaxInt(T, src).?;
                    try std.testing.expectEqual(src[0], value.minimum);
                    try std.testing.expectEqual(src[src.len - 1], value.maximum);

                    // Swap extrema positions so maxInt is at index 0 and minInt at len - 1.
                    src[0] = std.math.maxInt(T);
                    src[src.len - 1] = std.math.minInt(T);
                    const swapped = z.minMaxInt(T, src).?;
                    try std.testing.expectEqual(src[src.len - 1], swapped.minimum);
                    try std.testing.expectEqual(src[0], swapped.maximum);
                }
            }
        }
    }
}

test "integer extrema respect leading and trailing protected pages across bulk and L2 prefetch boundaries" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const live_bytes = std.mem.alignForward(usize, 48 * 1024, page);
    const mapping = try std.posix.mmap(null, live_bytes + page * 2, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const middle = mapping[page..][0..live_bytes];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(middle.ptr)), live_bytes, .{ .READ = true, .WRITE = true }));

    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64 }) |T| {
        const N: usize = 32 / @sizeOf(T);
        const l2_elems: usize = 32768 / @sizeOf(T);
        const live: []T = @ptrCast(@alignCast(middle));
        const boundaries = [_]usize{
            4 * N - 1,
            4 * N,
            4 * N + 1,
            5 * N - 1,
            5 * N,
            5 * N + 1,
            8 * N - 1,
            8 * N,
            8 * N + 1,
            16 * N - 1,
            16 * N,
            16 * N + 1,
            24 * N - 1,
            24 * N,
            24 * N + 1,
            l2_elems - 1,
            l2_elems,
            l2_elems + 1,
            l2_elems + 8 * N,
            l2_elems + 24 * N - 1,
            l2_elems + 24 * N,
            l2_elems + 24 * N + 1,
            live.len - 1,
            live.len,
        };

        for (boundaries) |len| {
            if (len == 0 or len > live.len) continue;
            for ([_][]T{ live[0..len], live[live.len - len ..] }) |src| {
                const neutral: T = if (@typeInfo(T).int.signedness == .signed) -1 else 1;
                @memset(src, neutral);
                src[0] = std.math.minInt(T);
                src[len / 2] = 0;
                src[len - 1] = std.math.maxInt(T);
                std.mem.doNotOptimizeAway(src.ptr);
                const got = z.minMaxInt(T, src).?;
                try std.testing.expectEqual(std.math.minInt(T), got.minimum);
                try std.testing.expectEqual(std.math.maxInt(T), got.maximum);
            }
        }
    }
}

test "unsigned saturating sums respect leading and trailing protected pages across all 10 pairs" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const live_bytes = std.mem.alignForward(usize, 32 * 1024, page);
    const mapping = try std.posix.mmap(null, live_bytes + page * 2, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const middle = mapping[page..][0..live_bytes];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(middle.ptr)), live_bytes, .{ .READ = true, .WRITE = true }));

    const pairs = .{
        .{ u8, u8 },   .{ u8, u16 },  .{ u8, u32 },  .{ u8, u64 },
        .{ u16, u16 }, .{ u16, u32 }, .{ u16, u64 }, .{ u32, u32 },
        .{ u32, u64 }, .{ u64, u64 },
    };
    const long_lens = [_]usize{ 255, 256, 257, 511, 512, 513, 1023, 1024, 1025, 2047, 2048, 2049, 4095, 4096 };
    inline for (pairs) |pair| {
        const T = pair[0];
        const Acc = pair[1];
        // Empty slice pointing directly into PROT_NONE must return 0 without faulting.
        const guard_empty: []const T = @as([*]const T, @ptrCast(@alignCast(mapping.ptr)))[0..0];
        try std.testing.expectEqual(@as(Acc, 0), z.sumOrderedAs(T, Acc, guard_empty, .saturating));
        try std.testing.expectEqual(@as(Acc, 0), z.sumTreeAs(T, Acc, guard_empty, .saturating));

        const live: []T = @ptrCast(@alignCast(middle));
        const max_live = live.len;
        // Sweep all short/medium lengths 0..135 plus bulk/flush boundaries against both guards.
        for (0..136 + long_lens.len) |idx| {
            const len = if (idx < 136) idx else long_lens[idx - 136];
            if (len > max_live) continue;
            for ([_][]T{ live[0..len], live[max_live - len ..][0..len] }) |src| {
                // Non-saturating full-scan pattern + saturating full-range pattern.
                for (0..2) |pat| {
                    var expected: u128 = 0;
                    for (src, 0..) |*slot, i| {
                        const val: T = if (pat == 0)
                            (if (Acc == u8) @intFromBool(i % 64 == 0) else @intFromBool(i % 2 == 0))
                        else
                            @truncate((@as(u64, i) *% 0x9e37_79b9_7f4a_7c15) ^ 0xd1b5_4a32_d192_ed03);
                        slot.* = val;
                        expected += val;
                    }
                    const lim: u128 = std.math.maxInt(Acc);
                    const exp: Acc = @intCast(@min(expected, lim));
                    std.mem.doNotOptimizeAway(src.ptr);
                    try std.testing.expectEqual(exp, z.sumOrderedAs(T, Acc, src, .saturating));
                    try std.testing.expectEqual(exp, z.sumTreeAs(T, Acc, src, .saturating));
                }
            }
        }
    }
}

test "SIMD tails never read or write a neighboring protected page" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const input_mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(input_mapping);
    const output_mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(output_mapping);
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(input_mapping.ptr + page)), page, .{ .READ = true, .WRITE = true }));
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(output_mapping.ptr + page)), page, .{ .READ = true, .WRITE = true }));
    const input = input_mapping[page..][0..page];
    const output = output_mapping[page..][0..page];
    @memset(input, 0x81);
    for (0..130) |len| {
        const src = input[page - len ..];
        const dst = output[page - len ..];
        @memset(output, 99);
        try std.testing.expectEqual(@as(usize, 0), z.countIf(u8, src, starts));
        try std.testing.expect(z.findFirst(u8, src, starts) == null);
        try z.map(u8, src, dst, identity);
        try std.testing.expectEqualSlices(u8, src, dst);
        try std.testing.expectEqual(@as(u8, 99), output[page - len - 1]);
        inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |n| {
            const D = z.Block(u8, .{ .fixed = n });
            @memset(output, 99);
            var it = D.chunks(len);
            while (it.full()) |c| c.store(dst, c.load(src));
            if (it.tail()) |t| {
                const value = t.loadOr(src, 0);
                try std.testing.expectEqual(@as(usize, 0), starts(D, value).andWith(t.active()).count());
                t.store(dst, value);
            }
            try std.testing.expectEqualSlices(u8, src, dst);
            try std.testing.expectEqual(@as(u8, 99), output[page - len - 1]);
        }
    }
    // A zero-length slice may point directly into an inaccessible page.
    try std.testing.expectEqual(@as(usize, 0), z.countIf(u8, input_mapping[0..0], starts));
    try z.map(u8, input_mapping[0..0], output_mapping[0..0], identity);
    const D = z.Block(u8, .{ .fixed = 4 });
    const invalid: D.Indices = @splat(std.math.maxInt(usize));
    const gathered: [4]u8 = D.gather(input_mapping[0..0], invalid, D.Mask.splat(false), 7);
    try std.testing.expectEqualSlices(u8, &.{ 7, 7, 7, 7 }, &gathered);
    D.scatter(output_mapping[0..0], invalid, D.Mask.splat(false), D.splat(1));
    try std.testing.expectEqual(@as(usize, 0), D.compressStore(output_mapping[0..0], D.Mask.splat(false), D.splat(1)));
}

test "storeWithInsert writes its exact prefix from overlapping byte blocks at protected pages" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const live = mapping[page..][0..page];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(live.ptr)), page, .{ .READ = true, .WRITE = true }));

    inline for (.{ u8, i8 }) |T| inline for (.{ 8, 16, 32 }) |n| {
        try checkStoreWithInsertEdges(T, n, live, false);
        if (n <= 16) try checkStoreWithInsertEdges(T, n, live, true);
    };
}

fn checkStoreWithInsertEdges(comptime T: type, comptime n: usize, live: []u8, comptime endpoints_only: bool) !void {
    const D = z.Block(T, .{ .fixed = n });
    const len = n + 1;
    const inserted: u8 = 0xe3;
    const sentinel: u8 = 0xa5;
    var source: [n]u8 = undefined;
    for (&source, 0..) |*byte, lane| byte.* = @truncate(0x97 + 13 * lane);
    var ends = [_]bool{ false, true };
    if (endpoints_only) std.mem.doNotOptimizeAway(&ends);
    for ([_]usize{ 0, live.len - len }) |start| {
        const dst = live[start..][0..len];
        const neighbor = &live[if (start == 0) len else start - 1];
        for (0..if (endpoints_only) ends.len else len) |i| {
            const position: usize = if (endpoints_only) (if (ends[i]) n else 0) else i;
            var expected: [len]u8 = undefined;
            for (&expected, 0..) |*byte, lane| {
                byte.* = if (lane < position) source[lane] else if (lane == position) inserted else source[lane - 1];
            }
            // Test coincident starts and a source shifted one byte into the destination.
            for (0..2) |offset| {
                neighbor.* = sentinel;
                @memset(dst, 0x5b);
                const src = dst[offset..][0..n];
                @memcpy(src, &source);
                std.mem.doNotOptimizeAway(src.ptr);
                const value = D.load(std.mem.bytesAsSlice(T, src));
                D.storeWithInsert(std.mem.bytesAsSlice(T, dst), value, position, @bitCast(inserted));
                try std.testing.expectEqualSlices(u8, &expected, dst);
                try std.testing.expectEqual(sentinel, neighbor.*);
            }
        }
    }
}

test "compressStore preserves all 8 and 16-lane masks at an exact destination boundary" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const use_neon = comptime builtin.cpu.arch == .aarch64 and builtin.zig_backend == .stage2_llvm and
        std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 2, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(mapping.ptr, page, .{ .READ = true, .WRITE = true }));
    const bytes = mapping[0..page];
    inline for (.{ u8, i8 }) |T| inline for (.{ 8, 16 }) |lanes| {
        const D = z.Block(T, .{ .fixed = lanes });
        const input: [16]u8 = .{ 153, 1, 250, 32, 0, 255, 9, 200, 77, 8, 131, 4, 20, 35, 65, 127 };
        for (0..(@as(usize, 1) << lanes)) |bits| {
            const count: usize = @popCount(bits);
            const start = page - count;
            bytes[start - 1] = 84;
            @memset(bytes[start..], 0xa5);
            const dst = std.mem.bytesAsSlice(T, bytes[start..]);
            const mask = D.Mask.fromBits(bits);
            const value: D.V = @bitCast(input[0..lanes].*);
            const written = if (use_neon and lanes == 16)
                D.compressStoreNeon(dst, mask, value)
            else
                D.compressStore(dst, mask, value);
            try std.testing.expectEqual(count, written);
            try std.testing.expectEqual(@as(u8, 84), bytes[start - 1]);
            var expected: [lanes]u8 = @splat(0);
            var i: usize = 0;
            for (input[0..lanes], 0..) |byte, lane| {
                if ((bits >> @intCast(lane)) & 1 == 0) continue;
                expected[i] = byte;
                i += 1;
            }
            try std.testing.expectEqualSlices(u8, expected[0..count], bytes[start..]);
            try std.testing.expectEqual(expected, @as([lanes]u8, @bitCast(D.compress(mask, value))));
        }
    };
}

test "compressStore preserves all 8-lane dword masks at an exact destination boundary" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 2, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(mapping.ptr, page, .{ .READ = true, .WRITE = true }));
    const words: []u32 = @ptrCast(@alignCast(mapping));
    const boundary = page / @sizeOf(u32);
    const sentinel: u32 = 0x5a5a_5a5a;
    const input: [8]u32 = .{ 0x8000_0000, 0x7fc1_2345, 0xffc0_1234, 0, 0xffff_ffff, 0x7f80_0000, 0x1234_5678, 0xff80_0000 };
    inline for (.{ u32, i32, f32 }) |T| {
        const D = z.Block(T, .{ .fixed = 8 });
        const value: D.V = @bitCast(input);
        for (0..256) |bits| {
            const mask = D.Mask.fromBits(bits);
            var expected: [8]u32 = @splat(0);
            var count: usize = 0;
            for (input, 0..) |word, lane| {
                if ((bits >> @intCast(lane)) & 1 == 0) continue;
                expected[count] = word;
                count += 1;
            }

            const exact = words[boundary - count .. boundary];
            words[boundary - count - 1] = sentinel;
            @memset(exact, sentinel);
            try std.testing.expectEqual(count, D.compressStore(@ptrCast(exact), mask, value));
            try std.testing.expectEqualSlices(u32, expected[0..count], exact);
            try std.testing.expectEqual(sentinel, words[boundary - count - 1]);
            try std.testing.expectEqual(expected, @as([8]u32, @bitCast(D.compress(mask, value))));

            const roomy = words[0..8];
            @memset(roomy, sentinel);
            try std.testing.expectEqual(count, D.compressStore(@ptrCast(roomy), mask, value));
            try std.testing.expectEqualSlices(u32, expected[0..count], roomy[0..count]);
            for (roomy[count..]) |word| try std.testing.expectEqual(sentinel, word);
        }
        const inaccessible = words[boundary..][0..8];
        var empty: u8 = 0;
        std.mem.doNotOptimizeAway(&empty);
        try std.testing.expectEqual(0, D.compressStore(@ptrCast(inaccessible), D.Mask.fromBits(empty), value));
    }
}

test "AVX2 compressStore writes only its stable 32-lane prefix" {
    if (comptime (builtin.os.tag != .linux and builtin.os.tag != .macos) or builtin.cpu.arch != .x86_64 or
        builtin.zig_backend != .stage2_llvm or !std.Target.x86.featureSetHasAll(builtin.cpu.features, &.{ .avx2, .popcnt }))
        return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 2, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(mapping.ptr, page, .{ .READ = true, .WRITE = true }));
    const bytes = mapping[0..page];
    inline for (.{ u8, i8 }) |T| {
        const D = z.Block(T, .{ .fixed = 32 });
        var input: [32]u8 = undefined;
        for (&input, 0..) |*byte, lane| byte.* = @truncate(0xb7 + 13 * lane);
        std.mem.doNotOptimizeAway(&input);
        for (0..65_537) |seed| {
            const bits: u32 = if (seed == 65_536) std.math.maxInt(u32) else @as(u32, @intCast(seed)) | (@as(u32, @as(u16, @intCast(seed)) *% 0x9e37) << 16);
            const count: usize = @popCount(bits);
            const start = page - count;
            bytes[start - 1] = 0x81;
            @memset(bytes[start..], 0xa5);
            const dst = std.mem.bytesAsSlice(T, bytes[start..]);
            const actual = D.compressStore(dst, D.Mask.fromBits(bits), @bitCast(input));
            try std.testing.expectEqual(count, actual);
            try std.testing.expectEqual(@as(u8, 0x81), bytes[start - 1]);
            var offset: usize = 0;
            for (input, 0..) |byte, lane| {
                if ((bits >> @intCast(lane)) & 1 == 0) continue;
                try std.testing.expectEqual(byte, bytes[start + offset]);
                offset += 1;
            }
        }
    }
}

test "expandLoad reads only its dense prefix at protected pages" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const live = mapping[page..][0..page];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(live.ptr)), page, .{ .READ = true, .WRITE = true }));

    inline for (.{ u8, u16, i16, u32, u64 }) |T| {
        const cells: []T = @ptrCast(@alignCast(mapping));
        const page_elements = page / @sizeOf(T);
        inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |lanes| {
            if (lanes <= 8) {
                for (0..(@as(usize, 1) << lanes)) |bits| {
                    try checkExpandLoadEdges(T, lanes, cells, page_elements, bits);
                }
            } else {
                const all: u64 = std.math.maxInt(@Int(.unsigned, lanes));
                const high = @as(u64, 1) << (lanes - 1);
                for ([_]u64{ 0, 1, high, high | 1, 0xf00f_9669_c33c_a55a & all, all - 1, all }) |bits| {
                    try checkExpandLoadEdges(T, lanes, cells, page_elements, bits);
                }
                if (T == u8 and lanes <= 32) {
                    const Word = @Int(.unsigned, lanes);
                    for (1..lanes) |count| {
                        const low: Word = (@as(Word, 1) << @intCast(count)) - 1;
                        for (0..lanes) |start| {
                            try checkExpandLoadEdges(T, lanes, cells, page_elements, std.math.rotl(Word, low, start));
                        }
                    }
                }
            }
        }
    }
}

fn checkExpandLoadEdges(comptime T: type, comptime lanes: usize, cells: []T, page: usize, bits: u64) !void {
    const D = z.Block(T, .{ .fixed = lanes });
    var dense: [lanes]T = undefined;
    for (&dense, 0..) |*v, i| v.* = @intCast(128 + i);
    const count: usize = @popCount(bits);
    const first = cells[page..][0..count];
    const last = cells[2 * page - count ..][0..count];
    @memcpy(first, dense[0..count]);
    @memcpy(last, dense[0..count]);
    // The declared suffix extends into the protected page. An empty mask makes it entirely unreadable.
    const protected_suffix = cells[2 * page - count ..][0..lanes];
    const fill: T = 97;
    var expected: [lanes]T = @splat(fill);
    for (&expected, 0..) |*value, lane| {
        const bit = @as(u64, 1) << @intCast(lane);
        if (bits & bit != 0) value.* = dense[@popCount(bits & (bit - 1))];
    }
    for ([_][]const T{ first, last, protected_suffix }) |src| {
        std.mem.doNotOptimizeAway(src.ptr);
        const actual: [lanes]T = D.expandLoad(src, D.Mask.fromBits(bits), fill);
        try std.testing.expectEqualSlices(T, &expected, &actual);
    }
}

test "expandBitmapInto guards the dense source bitmap and destination edges" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 7, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    for ([_]usize{ 1, 3, 5 }) |index| {
        try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(mapping[index * page ..].ptr)), page, .{ .READ = true, .WRITE = true }));
    }

    try checkExpandBitmapPages(u32, 277, mapping, page);
    try checkExpandBitmapPages(u64, 277, mapping, page);
    try checkExpandBitmapPages(u8, 1081, mapping, page);
    try checkExpandBitmapPages(i8, 1081, mapping, page);
    try checkExpandBitmapPages(u16, 1081, mapping, page);
    try checkExpandBitmapPages(i16, 1081, mapping, page);

    // The upper nibble consumes the only source value. Its lower neighbor
    // must still fill four lanes when the dense cursor has reached zero.
    const src_page: []u64 = @ptrCast(@alignCast(mapping[page..][0..page]));
    const dst_page: []u64 = @ptrCast(@alignCast(mapping[3 * page ..][0..page]));
    const bitmap_page = mapping[5 * page ..][0..page];
    const src = src_page[src_page.len - 1 ..];
    const dst = dst_page[dst_page.len - 8 ..];
    const bitmap = bitmap_page[page - 1 ..];
    src[0] = 0xfff8_1234_5678_9abc;
    bitmap[0] = 0x80;
    const expected = [_]u64{ 9, 9, 9, 9, 9, 9, 9, src[0] };
    try z.expandBitmapInto(u64, src, bitmap, 0, dst, 9);
    try std.testing.expectEqualSlices(u64, &expected, dst);
    dst[0] = src[0];
    try z.expandBitmapInto(u64, dst[0..1], bitmap, 0, dst, 9);
    try std.testing.expectEqualSlices(u64, &expected, dst);
}

fn checkExpandBitmapPages(comptime T: type, comptime count: usize, mapping: []align(std.heap.page_size_min) u8, page: usize) !void {
    const Bits = @Int(.unsigned, @bitSizeOf(T));
    const src_page: []T = @ptrCast(@alignCast(mapping[page..][0..page]));
    const dst_page: []T = @ptrCast(@alignCast(mapping[3 * page ..][0..page]));
    const bitmap_page = mapping[5 * page ..][0..page];
    const fill: T = @bitCast(@as(Bits, @truncate(@as(u64, 0xfff8_0000_ffc1_2345))));
    const offset = 7;
    const bytes = (offset + count + 7) / 8;
    var expected: [count]T = undefined;
    var dense: [count]T = undefined;

    for (0..4) |scenario| {
        const at_end = scenario % 2 != 0;
        const bitmap = if (at_end) bitmap_page[page - bytes ..] else bitmap_page[0..bytes];
        @memset(bitmap, 0xa5);
        if (scenario >= 2) {
            @memset(bitmap[4..18], 0xff);
            @memset(bitmap[18..32], 0);
        }
        var used: usize = 0;
        for (&expected, 0..) |*value, index| {
            const bit = offset + index;
            value.* = fill;
            if (bitmap[bit / 8] & (@as(u8, 1) << @as(u3, @truncate(bit))) != 0) {
                dense[used] = @bitCast(@as(Bits, @truncate(@as(u64, @intCast(index)) *% 0x2624_b1e5_1462_3579)));
                value.* = dense[used];
                used += 1;
            }
        }
        const src = if (at_end) src_page[src_page.len - used ..] else src_page[0..used];
        const dst = if (at_end) dst_page[dst_page.len - count ..] else dst_page[0..count];
        @memcpy(src, dense[0..used]);
        std.mem.doNotOptimizeAway(src.ptr);
        std.mem.doNotOptimizeAway(bitmap.ptr);
        try z.expandBitmapInto(T, src, bitmap, offset, dst, fill);
        try std.testing.expectEqualSlices(T, &expected, dst);
        try std.testing.expectError(error.LengthMismatch, z.expandBitmapInto(T, src[0 .. used - 1], bitmap, offset, dst, fill));
        try std.testing.expectEqualSlices(T, &expected, dst);

        @memcpy(dst[0..used], dense[0..used]);
        try z.expandBitmapInto(T, dst[0..used], bitmap, offset, dst, fill);
        try std.testing.expectEqualSlices(T, &expected, dst);

        @memset(bitmap, 0);
        const unreadable: []const T = @ptrCast(@alignCast(mapping[2 * page ..][0..0]));
        try z.expandBitmapInto(T, unreadable, bitmap, offset, dst, fill);
        for (dst) |value| try std.testing.expectEqual(fill, value);
    }
}

test "compressBitmapInto guards the source bitmap and exact output edges" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 7, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    for ([_]usize{ 1, 3, 5 }) |index| {
        try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(mapping[index * page ..].ptr)), page, .{ .READ = true, .WRITE = true }));
    }
    for ([_]usize{ 1, 7, 8, 31, 32, 33, 63, 64, 65, 277 }) |len| {
        inline for (.{ u8, u32, u64 }) |T| try checkCompressBitmapPages(T, len, 0xa7, null, mapping, page);
    }
    // Clip head and tail bits across the first two SIMD population batches.
    // Null and sparse bitmaps exercise skipping and resuming at both page edges.
    for ([_]usize{ 1023, 1031, 1032, 1033, 1105, 2056, 2057, 2073 }) |len| {
        for ([_]u8{ 0xa7, 0x00 }) |pattern| {
            try checkCompressBitmapPages(u8, len, pattern, null, mapping, page);
        }
        for ([_]usize{ 0, 72, @min(1032, len - 1), len - 1 }) |selected| {
            try checkCompressBitmapPages(u8, len, 0, selected, mapping, page);
        }
    }
}

fn checkCompressBitmapPages(comptime T: type, len: usize, pattern: u8, selected: ?usize, mapping: []align(std.heap.page_size_min) u8, page: usize) !void {
    const src_page: []T = @ptrCast(@alignCast(mapping[page..][0..page]));
    const dst_page: []T = @ptrCast(@alignCast(mapping[3 * page ..][0..page]));
    const bitmap_page = mapping[5 * page ..][0..page];
    const max_len = if (T == u8) 2073 else 277;
    var expected: [max_len]T = undefined;
    var original: [max_len]T = undefined;
    for (original[0..len], 0..) |*v, i| v.* = @truncate(@as(u64, @intCast(i)) *% 0x5f68_2210_9372_9ca1);
    for (0..8) |offset| {
        const bytes = (offset + len + 7) / 8;
        for ([_]bool{ false, true }) |at_end| {
            const bitmap = if (at_end) bitmap_page[page - bytes ..] else bitmap_page[0..bytes];
            const src = if (at_end) src_page[src_page.len - len ..] else src_page[0..len];
            @memset(bitmap, pattern);
            if (selected) |index| {
                const bit = offset + index;
                bitmap[bit / 8] |= @as(u8, 1) << @as(u3, @truncate(bit));
                const last_bit = offset + len - 1;
                bitmap[last_bit / 8] |= @as(u8, 1) << @as(u3, @truncate(last_bit));
            }
            // Set every ignored edge bit: none may contribute to capacity.
            bitmap[0] |= (@as(u8, 1) << @as(u3, @intCast(offset))) - 1;
            const end: u3 = @truncate(offset + len);
            if (end != 0) bitmap[bytes - 1] |= @as(u8, 0xff) << end;
            var count: usize = 0;
            for (original[0..len], 0..) |value, i| {
                const bit = offset + i;
                if (bitmap[bit / 8] >> @as(u3, @truncate(bit)) & 1 == 0) continue;
                expected[count] = value;
                count += 1;
            }
            const dst = if (at_end) dst_page[dst_page.len - count ..] else dst_page[0..count];
            @memcpy(src, original[0..len]);
            std.mem.doNotOptimizeAway(src.ptr);
            std.mem.doNotOptimizeAway(bitmap.ptr);
            if (count != 0) {
                @memset(dst, 0xa9);
                try std.testing.expectError(error.InsufficientCapacity, z.compressBitmapInto(T, src, bitmap, offset, dst[0 .. count - 1]));
                for (dst) |value| try std.testing.expectEqual(@as(T, 0xa9), value);
                try std.testing.expectError(error.InsufficientCapacity, z.compressBitmapInto(T, src, bitmap, offset, src[0 .. count - 1]));
                try std.testing.expectEqualSlices(T, original[0..len], src);
            }
            try std.testing.expectEqual(count, try z.compressBitmapInto(T, src, bitmap, offset, dst));
            try std.testing.expectEqualSlices(T, expected[0..count], dst);
            try std.testing.expectEqual(count, try z.compressBitmapInto(T, src, bitmap, offset, src));
            try std.testing.expectEqualSlices(T, expected[0..count], src[0..count]);
            try std.testing.expectEqualSlices(T, original[count..len], src[count..]);
        }
    }
}

fn removeSpace(comptime D: type, value: D.V) D.Mask {
    return D.ne(value, D.splat(' '));
}

fn nonzeroGreaterThan90(comptime D: type, value: D.V) D.Mask {
    std.debug.assert(D.ne(value, D.splat(0)).all());
    return D.gt(value, D.splat(90));
}

test "native byte filter resumes at the first unwritten hit for every capacity" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 2, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(mapping.ptr, page, .{ .READ = true, .WRITE = true }));
    const bytes = mapping[0..page];
    var src: [103]u8 = undefined;
    var indices: [src.len]usize = undefined;
    var total: usize = 0;
    for (&src, 0..) |*byte, i| {
        byte.* = if ((i * 7 + i / 4) % 13 < 5) ' ' else @intCast(i + 65);
        if (byte.* != ' ') {
            indices[total] = i;
            total += 1;
        }
    }
    std.mem.doNotOptimizeAway(&src);
    for (0..total + 1) |capacity| {
        const start = page - capacity;
        bytes[start - 1] = 0x81;
        @memset(bytes[start..], 0xa5);
        const dst = bytes[start..];
        const result = z.filterInto(u8, &src, dst, removeSpace);
        try std.testing.expectEqual(capacity, result.written);
        try std.testing.expectEqual(if (capacity == total) src.len else indices[capacity], result.consumed);
        for (dst, indices[0..capacity]) |byte, index| try std.testing.expectEqual(src[index], byte);
        try std.testing.expectEqual(@as(u8, 0x81), bytes[start - 1]);
        var resumed: [src.len]u8 = undefined;
        const tail = z.filterInto(u8, src[result.consumed..], &resumed, removeSpace);
        try std.testing.expectEqual(src.len - result.consumed, tail.consumed);
        try std.testing.expectEqual(total - capacity, tail.written);
        for (resumed[0..tail.written], indices[capacity..total]) |byte, index| try std.testing.expectEqual(src[index], byte);
    }
}

test "native byte filter short tails use only input values and exact memory" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 5, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const source = mapping[page..][0..page];
    const target = mapping[3 * page ..][0..page];
    for ([_][]u8{ source, target }) |live| {
        const ptr = @as([*]align(std.heap.page_size_min) u8, @alignCast(live.ptr));
        try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(ptr, page, .{ .READ = true, .WRITE = true }));
    }
    for (0..66) |len| {
        for ([_][]u8{ source[0..len], source[page - len ..] }) |src| {
            var positions: [65]usize = undefined;
            var total: usize = 0;
            for (src, 0..) |*byte, i| {
                byte.* = @intCast((i * 31 + 7) % 251 + 1);
                if (byte.* > 90) {
                    positions[total] = i;
                    total += 1;
                }
            }
            std.mem.doNotOptimizeAway(src.ptr);
            for (0..total + 1) |capacity| {
                const dst = target[page - capacity ..];
                target[page - capacity - 1] = 0xa5;
                const result = z.filterInto(u8, src, dst, nonzeroGreaterThan90);
                try std.testing.expectEqual(capacity, result.written);
                try std.testing.expectEqual(if (capacity == total) len else positions[capacity], result.consumed);
                for (dst, positions[0..capacity]) |value, i| try std.testing.expectEqual(src[i], value);
                try std.testing.expectEqual(@as(u8, 0xa5), target[page - capacity - 1]);
            }
        }
    }
}

test "native byte filter handles every short mask at both protected boundaries" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 5, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const source = mapping[page..][0..page];
    const target = mapping[3 * page ..][0..page];
    for ([_][]u8{ source, target }) |live| {
        try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(live.ptr)), page, .{ .READ = true, .WRITE = true }));
    }
    const sentinel: u8 = 0xa5;
    inline for (.{ u8, i8 }) |T| {
        for (0..8) |len| {
            for ([_][]u8{ source[0..len], source[page - len ..] }) |source_bytes| {
                const src: []T = @ptrCast(source_bytes);
                for (0..(@as(usize, 1) << @intCast(len))) |mask| {
                    var positions: [7]usize = undefined;
                    var count: usize = 0;
                    for (src, 0..) |*value, index| {
                        const keep = mask & (@as(usize, 1) << @intCast(index)) != 0;
                        const other: T = @intCast(index + 1);
                        value.* = if (keep) @intCast(97 + index) else if (T == i8) -other else other;
                        if (keep) {
                            positions[count] = index;
                            count += 1;
                        }
                    }
                    std.mem.doNotOptimizeAway(src.ptr);
                    for (0..len + 2) |capacity| {
                        const expected = @min(capacity, count);
                        for ([_]usize{ 0, page - capacity }) |start| {
                            const dst_bytes = target[start..][0..capacity];
                            const dst: []T = @ptrCast(dst_bytes);
                            @memset(dst_bytes, sentinel);
                            if (start != 0) target[start - 1] = sentinel;
                            if (start + capacity < page) target[start + capacity] = sentinel;
                            const result = z.filterInto(T, src, dst, nonzeroGreaterThan90);
                            try std.testing.expectEqual(expected, result.written);
                            try std.testing.expectEqual(if (expected == count) len else positions[expected], result.consumed);
                            for (0..expected) |index| try std.testing.expectEqual(src[positions[index]], dst[index]);
                            try std.testing.expect(std.mem.allEqual(u8, dst_bytes[expected..], sentinel));
                            if (start != 0) try std.testing.expectEqual(sentinel, target[start - 1]);
                            if (start + capacity < page) try std.testing.expectEqual(sentinel, target[start + capacity]);
                        }
                    }
                }
            }
        }
    }
}

test "native byte filter crosses retained batches without overrunning either slice" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 5, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const source = mapping[page..][0..page];
    const target = mapping[3 * page ..][0..page];
    for ([_][]u8{ source, target }) |live| {
        try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(live.ptr)), page, .{ .READ = true, .WRITE = true }));
    }
    for ([_]usize{ 127, 128, 129, 130, 135, 136, 255, 256, 257, 383, 384, 385 }) |len| {
        for ([_][]u8{ source[0..len], source[page - len ..] }) |src| {
            for ([_]usize{ 0, @min(127, len), @min(128, len), @min(129, len), @min(256, len), len, len + 1 }) |capacity| {
                for ([_][]u8{ target[0..capacity], target[page - capacity ..] }) |dst| {
                    const Pattern = enum { all_kept, mixed_tail, all_dropped, late_hit, dropped_prefix, dropped_middle, kept_prefix_only, hit_at_block_start };
                    for (std.meta.tags(Pattern)) |pattern| {
                        for (src, 0..) |*value, index| {
                            const keep = switch (pattern) {
                                .all_kept => true,
                                .mixed_tail => index < 128 or index % 3 == 1,
                                .all_dropped => false,
                                .late_hit => index == len - 1,
                                .dropped_prefix => index >= 96 and index % 3 == 1,
                                .dropped_middle => index < 128 or index >= 256,
                                .kept_prefix_only => index < 128,
                                .hit_at_block_start => index == 32 or index == 95,
                            };
                            value.* = if (keep) @intCast(65 + index % 61) else ' ';
                        }
                        std.mem.doNotOptimizeAway(src.ptr);
                        @memset(target, 0xa5);
                        var expected: [385]u8 = undefined;
                        var written: usize = 0;
                        var consumed = len;
                        for (src, 0..) |value, index| {
                            if (value == ' ') continue;
                            if (written == capacity) {
                                consumed = index;
                                break;
                            }
                            expected[written] = value;
                            written += 1;
                        }
                        const result = z.filterInto(u8, src, dst, removeSpace);
                        try std.testing.expectEqual(z.FilterResult{ .consumed = consumed, .written = written }, result);
                        try std.testing.expectEqualSlices(u8, expected[0..written], dst[0..written]);
                        const offset = @intFromPtr(dst.ptr) - @intFromPtr(target.ptr);
                        try std.testing.expect(std.mem.allEqual(u8, target[0..offset], 0xa5));
                        try std.testing.expect(std.mem.allEqual(u8, target[offset + written ..], 0xa5));
                    }
                }
            }
        }
    }
}

test "AVX2 gather preserves inactive bits and never reads their addresses" {
    if (comptime (builtin.os.tag != .linux and builtin.os.tag != .macos) or
        builtin.cpu.arch != .x86_64 or builtin.zig_backend != .stage2_llvm or
        !std.Target.x86.featureSetHas(builtin.cpu.features, .avx2)) return error.SkipZigTest;

    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const live = mapping[page..][0..page];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(live.ptr)), page, .{ .READ = true, .WRITE = true }));
    const original: []u32 = @ptrCast(@alignCast(live));
    for (original, 0..) |*word, i| word.* = @as(u32, @intCast(i)) *% 0x9e37_79b9;
    original[0] = 0x7f80_0001;
    original[original.len - 1] = 0x8000_0000;
    const fill_bits: u32 = 0x7fc0_1234;

    inline for (.{ u32, i32, f32 }) |T| {
        const src: []const T = @ptrCast(original);
        const fill: T = @bitCast(fill_bits);
        inline for (.{ 4, 8 }) |lanes| {
            const D = z.Block(T, .{ .fixed = lanes });
            for (0..(@as(usize, 1) << lanes)) |bits| {
                var offsets: [lanes]u32 = undefined;
                for (&offsets, 0..) |*offset, i| {
                    offset.* = if ((bits >> @intCast(i)) & 1 != 0)
                        @intCast(if (i == lanes - 1) original.len - 1 else i * 13)
                    else if (i % 2 == 0)
                        std.math.maxInt(u32) // One word into the preceding protected page.
                    else
                        @intCast(original.len); // First word of the following protected page.
                }
                std.mem.doNotOptimizeAway(&offsets);
                const data = if (bits == 0) src[src.len..] else src;
                const actual: [lanes]u32 = @bitCast(D.gatherAvx2(data, offsets, D.Mask.fromBits(@intCast(bits)), fill));
                for (actual, offsets, 0..) |word, offset, i| {
                    const expected = if ((bits >> @intCast(i)) & 1 != 0) original[offset] else fill_bits;
                    try std.testing.expectEqual(expected, word);
                }
            }
        }
    }
}
