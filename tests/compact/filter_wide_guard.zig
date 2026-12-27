const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

const WideTypes = .{ u16, i16, u32, i32, f32, u64, i64, f64 };

fn thresholdOf(comptime T: type) T {
    return switch (T) {
        u16 => 500,
        i16 => 0,
        u32 => 500,
        i32 => 0,
        f32 => 0.0,
        u64 => 500,
        i64 => 0,
        f64 => 0.0,
        else => unreachable,
    };
}

fn predGt(comptime T: type) type {
    const t = thresholdOf(T);
    return struct {
        fn call(comptime D: type, v: D.V) D.Mask {
            return D.gt(v, D.splat(t));
        }
    };
}

fn makeVal(comptime T: type, keep: bool, idx: usize) T {
    return switch (T) {
        u16 => if (keep) @as(u16, 501 + @as(u16, @intCast(idx % 60000))) else @as(u16, @intCast(idx % 501)),
        i16 => if (keep) @as(i16, 1 + @as(i16, @intCast(idx % 30000))) else -@as(i16, @intCast(idx % 30000)),
        u32 => if (keep) @as(u32, 501 + @as(u32, @intCast(idx))) else @as(u32, @intCast(idx % 501)),
        i32 => if (keep) @as(i32, 1 + @as(i32, @intCast(idx))) else -@as(i32, @intCast(idx)),
        f32 => if (keep) @as(f32, @floatFromInt(1 + (idx % 10000))) else -@as(f32, @floatFromInt(idx % 10000)),
        u64 => if (keep) @as(u64, 501 + @as(u64, @intCast(idx))) else @as(u64, @intCast(idx % 501)),
        i64 => if (keep) @as(i64, 1 + @as(i64, @intCast(idx))) else -@as(i64, @intCast(idx)),
        f64 => if (keep) @as(f64, @floatFromInt(1 + (idx % 100000))) else -@as(f64, @floatFromInt(idx % 100000)),
        else => unreachable,
    };
}

fn sentinelOf(comptime T: type) T {
    const U = @Int(.unsigned, @bitSizeOf(T));
    return @bitCast(@as(U, std.math.maxInt(U) / 255 * 0xa6));
}

fn fillPattern(comptime T: type, buf: []T, pat: usize) void {
    var rng = std.Random.DefaultPrng.init(0x51A7_0000 +% pat * 97 +% buf.len);
    const r = rng.random();
    for (buf, 0..) |*p, i| {
        const keep = switch (pat) {
            0 => false, // 0%
            1 => r.uintLessThan(u32, 100) < 5, // 5% sparse staging
            2 => r.uintLessThan(u32, 100) < 50, // 50% dense lookahead
            3 => r.uintLessThan(u32, 100) < 95, // 95% dense lookahead
            4 => true, // 100% 4-vec prefix
            5 => switch ((i / 64) % 4) { // transitions triggering nxt_cnt < N fallback
                0 => true,
                1 => false,
                2 => (i & 1) == 0,
                else => (i % 31) == 0,
            },
            else => unreachable,
        };
        p.* = makeVal(T, keep, i);
    }
}

fn refFilter(comptime T: type, src: []const T, cap: usize, expected: []T) z.FilterResult {
    const t = thresholdOf(T);
    var written: usize = 0;
    for (src, 0..) |v, i| {
        if (v > t) {
            if (written == cap) return .{ .consumed = i, .written = written };
            expected[written] = v;
            written += 1;
        }
    }
    return .{ .consumed = src.len, .written = written };
}

fn protect(bytes: []u8, read: bool, write: bool) !void {
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(bytes.ptr)), bytes.len, .{ .READ = read, .WRITE = write }));
}

// Leading and trailing PROT_NONE guard pages on BOTH src and dst across every
// wide type, short length, bulk boundary, selectivity pattern, and capacity stop.
test "wide filterInto respects PROT_NONE guard pages on leading and trailing edges of src and dst" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const live_bytes = page * 4;

    const src_map = try std.posix.mmap(null, live_bytes + page * 2, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(src_map);
    const src_live = src_map[page..][0..live_bytes];
    try protect(src_live, true, true);

    const dst_map = try std.posix.mmap(null, live_bytes + page * 2, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(dst_map);
    const dst_live = dst_map[page..][0..live_bytes];
    try protect(dst_live, true, true);

    const alloc = std.testing.allocator;
    const max_elems = 1025;
    const expected_raw = try alloc.alloc(u64, max_elems);
    defer alloc.free(expected_raw);

    const lengths = [_]usize{ 0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 31, 32, 33, 63, 64, 65, 96, 127, 128, 129, 255, 256, 257, 513, 1025 };

    inline for (WideTypes) |T| {
        const U = @Int(.unsigned, @bitSizeOf(T));
        const src_all: []T = @alignCast(std.mem.bytesAsSlice(T, src_live));
        const dst_all: []T = @alignCast(std.mem.bytesAsSlice(T, dst_live));
        const expected: []T = @as([*]T, @ptrCast(expected_raw.ptr))[0..max_elems];
        const sent = sentinelOf(T);
        const sent_u: U = @bitCast(sent);

        // Zero-length dst pointing directly into PROT_NONE must never touch dst.
        const prot_none_dst: []T = @as([*]T, @ptrCast(@alignCast(dst_map.ptr)))[0..0];
        for ([_]usize{ 0, 1, 3, 8, 16, 33, 129 }) |len| {
            const src_trail = src_all[src_all.len - len ..];
            fillPattern(T, src_trail, 2);
            const ref0 = refFilter(T, src_trail, 0, expected);
            std.mem.doNotOptimizeAway(src_trail.ptr);
            std.mem.doNotOptimizeAway(prot_none_dst.ptr);
            try std.testing.expectEqual(ref0, z.filterInto(T, src_trail, prot_none_dst, predGt(T).call));
        }

        for (lengths) |len| {
            for (0..6) |pat| {
                // Test both leading edge (offset 0 after leading PROT_NONE) and trailing edge (flush before trailing PROT_NONE).
                for (0..2) |edge| {
                    const src = if (edge == 0) src_all[0..len] else src_all[src_all.len - len ..];
                    fillPattern(T, src, pat);

                    const caps = [_]usize{ 0, 1, 3, 7, 8, 15, 16, 31, 32, 65, len };
                    for (caps) |cap| {
                        const ref = refFilter(T, src, cap, expected);

                        // Leading dst edge: dst starts right after leading PROT_NONE.
                        {
                            const dst = dst_all[0..cap];
                            @memset(dst, sent);
                            std.mem.doNotOptimizeAway(src.ptr);
                            std.mem.doNotOptimizeAway(dst.ptr);
                            const got = z.filterInto(T, src, dst, predGt(T).call);
                            try std.testing.expectEqual(ref, got);
                            try std.testing.expectEqualSlices(u8, std.mem.sliceAsBytes(expected[0..ref.written]), std.mem.sliceAsBytes(dst[0..got.written]));
                            for (dst[got.written..]) |v| try std.testing.expectEqual(sent_u, @as(U, @bitCast(v)));
                        }

                        // Trailing dst edge: dst[0..ref.written] ends flush against trailing PROT_NONE!
                        // Even when cap == ref.written, no byte past ref.written may be written.
                        {
                            const dst = dst_all[dst_all.len - ref.written ..];
                            @memset(dst, sent);
                            std.mem.doNotOptimizeAway(src.ptr);
                            std.mem.doNotOptimizeAway(dst.ptr);
                            const got = z.filterInto(T, src, dst, predGt(T).call);
                            try std.testing.expectEqual(ref, got);
                            try std.testing.expectEqualSlices(u8, std.mem.sliceAsBytes(expected[0..ref.written]), std.mem.sliceAsBytes(dst[0..got.written]));
                        }
                    }
                }
            }
        }
    }
}

// Strict exact-prefix write contract with roomy read-only suffix:
// dst[0..expected_written] ends flush at a page boundary, and dst[expected_written..dst.len]
// sits on a PROT_READ page. Any write (even a write-then-restore or masked store touching
// a non-selected lane) past dst[0..written] triggers SIGSEGV immediately.
test "wide filterInto never writes a roomy read-only suffix past result.written" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const rw_bytes = page * 3;
    const ro_bytes = page * 2;
    const mapping = try std.posix.mmap(null, page + rw_bytes + ro_bytes + page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);

    const rw_slice = mapping[page..][0..rw_bytes];
    const ro_slice = mapping[page + rw_bytes ..][0..ro_bytes];
    try protect(rw_slice, true, true);
    try protect(ro_slice, true, true);

    const src_map = try std.posix.mmap(null, rw_bytes + page * 2, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(src_map);
    const src_live = src_map[page..][0..rw_bytes];
    try protect(src_live, true, true);

    const alloc = std.testing.allocator;
    const max_elems = 1025;
    const expected_raw = try alloc.alloc(u64, max_elems);
    defer alloc.free(expected_raw);

    const lengths = [_]usize{ 0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 31, 32, 33, 63, 64, 65, 96, 127, 128, 129, 255, 256, 257, 513, 1025 };

    inline for (WideTypes) |T| {
        const U = @Int(.unsigned, @bitSizeOf(T));
        const sent = sentinelOf(T);
        const sent_u: U = @bitCast(sent);

        // Fill the read-only suffix with sentinels then lock it PROT_READ.
        try protect(ro_slice, true, true);
        @memset(@as([]T, @alignCast(std.mem.bytesAsSlice(T, ro_slice))), sent);
        try protect(ro_slice, true, false);

        const combined: []T = @alignCast(std.mem.bytesAsSlice(T, mapping[page..][0 .. rw_bytes + ro_bytes]));
        const boundary = rw_bytes / @sizeOf(T);
        const src_all: []T = @alignCast(std.mem.bytesAsSlice(T, src_live));
        const expected: []T = @as([*]T, @ptrCast(expected_raw.ptr))[0..max_elems];

        for (lengths) |len| {
            const src = src_all[src_all.len - len ..];
            for (0..6) |pat| {
                fillPattern(T, src, pat);
                const ref = refFilter(T, src, len, expected);
                const start = boundary - ref.written;

                // Test exact capacity AND roomy capacities extending into PROT_READ (including written == 0!).
                const extras = [_]usize{ 0, 1, 7, 16, 32, 128, 256 };
                for (extras) |extra| {
                    const cap = ref.written + extra;
                    const dst = combined[start..][0..cap];
                    @memset(combined[start..boundary], sent);
                    std.mem.doNotOptimizeAway(src.ptr);
                    std.mem.doNotOptimizeAway(dst.ptr);
                    const got = z.filterInto(T, src, dst, predGt(T).call);
                    try std.testing.expectEqual(ref, got);
                    try std.testing.expectEqualSlices(u8, std.mem.sliceAsBytes(expected[0..ref.written]), std.mem.sliceAsBytes(dst[0..got.written]));
                    // Confirm read-only suffix remains intact.
                    const check_ro = @min(extra, 64);
                    for (combined[boundary..][0..check_ro]) |v| try std.testing.expectEqual(sent_u, @as(U, @bitCast(v)));
                }
            }
        }
    }
}
