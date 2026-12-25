const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

const all_types = .{ u8, i8, u16, i16, u32, i32, f32, u64, i64, f64 };

fn mapOp(comptime T: type) type {
    return struct {
        fn vector(comptime D: type, v: D.V) D.V {
            return switch (@typeInfo(T)) {
                .int => v *% D.splat(3) +% D.splat(7),
                .float => v * D.splat(0.5) + D.splat(1.25),
                else => unreachable,
            };
        }
        fn scalar(x: T) T {
            return switch (@typeInfo(T)) {
                .int => x *% 3 +% 7,
                .float => x * 0.5 + 1.25,
                else => unreachable,
            };
        }
    };
}

fn zipOp(comptime T: type) type {
    return struct {
        fn vector(comptime D: type, a: D.V, b: D.V) D.V {
            return switch (@typeInfo(T)) {
                .int => (a *% D.splat(3)) +% b +% D.splat(5),
                .float => a * D.splat(0.5) + b + D.splat(1.25),
                else => unreachable,
            };
        }
        fn scalar(a: T, b: T) T {
            return switch (@typeInfo(T)) {
                .int => (a *% 3) +% b +% 5,
                .float => a * 0.5 + b + 1.25,
                else => unreachable,
            };
        }
    };
}

fn sample(comptime T: type, i: usize, salt: usize) T {
    return switch (@typeInfo(T)) {
        .int => @intCast(1 + ((i * 53 + salt * 17 + i / 5) % 119)),
        .float => @as(T, @floatFromInt(@as(i32, @intCast((i * 11 + salt * 5) % 89)) - 44)) * 0.25,
        else => unreachable,
    };
}

fn expectBits(comptime T: type, expected: T, actual: T) !void {
    const U = @Int(.unsigned, @bitSizeOf(T));
    try std.testing.expectEqual(@as(U, @bitCast(expected)), @as(U, @bitCast(actual)));
}

fn protect(region: []u8, writable: bool) !void {
    const prot: std.c.PROT = if (writable) .{ .READ = true, .WRITE = true } else .{ .READ = true };
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(region.ptr)), region.len, prot));
}

noinline fn verifyProtNoneForType(
    comptime T: type,
    guard_ptr: [*]T,
    live_a: []T,
    live_b: []T,
    live_d: []T,
) !void {
    const M = mapOp(T);
    const Z = zipOp(T);

    // Zero-length slice pointing directly into PROT_NONE must not fault.
    try z.map(T, guard_ptr[0..0], guard_ptr[0..0], M.vector);
    try z.zip(T, guard_ptr[0..0], guard_ptr[0..0], guard_ptr[0..0], Z.vector);

    const stream_a = 16384 / @sizeOf(T);
    const stream_b = 32768 / @sizeOf(T);
    const stream_c = 65536 / @sizeOf(T);
    const bulk_lens = [_]usize{
        255,          256,      257,
        1023,         1024,     1025,
        stream_a - 1, stream_a, stream_a + 1,
        stream_b - 1, stream_b, stream_b + 1,
        stream_c - 1, stream_c, stream_c + 1,
    };

    var len_list: [130 + bulk_lens.len]usize = undefined;
    for (0..130) |i| len_list[i] = i;
    for (bulk_lens, 0..) |l, i| len_list[130 + i] = l;

    for (len_list) |len| {
        if (len > live_a.len) continue;
        // Place slices flush against leading PROT_NONE, trailing PROT_NONE, and shifted by 1 element.
        const max_starts: usize = if (len <= 65 and len + 1 <= live_a.len) 4 else 2;
        const starts = [4]usize{
            0,
            live_a.len - len,
            1,
            live_a.len - len -| 1,
        };
        for (starts[0..max_starts]) |start| {
            const sa = live_a[start .. start + len];
            const sb = live_b[start .. start + len];
            const sd = live_d[start .. start + len];

            for (sa, 0..) |*v, i| v.* = sample(T, i, 1);
            for (sb, 0..) |*v, i| v.* = sample(T, i, 2);

            std.mem.doNotOptimizeAway(sa.ptr);
            std.mem.doNotOptimizeAway(sb.ptr);
            std.mem.doNotOptimizeAway(sd.ptr);

            // Disjoint map
            try z.map(T, sa, sd, M.vector);
            for (0..len) |i| try expectBits(T, M.scalar(sa[i]), sd[i]);

            // Non-idempotent in-place map (dst == src)
            @memcpy(sd, sa);
            try z.map(T, sd, sd, M.vector);
            for (0..len) |i| try expectBits(T, M.scalar(sa[i]), sd[i]);

            // Disjoint zip
            try z.zip(T, sa, sb, sd, Z.vector);
            for (0..len) |i| try expectBits(T, Z.scalar(sa[i], sb[i]), sd[i]);

            // In-place zip (dst == a)
            @memcpy(sd, sa);
            try z.zip(T, sd, sb, sd, Z.vector);
            for (0..len) |i| try expectBits(T, Z.scalar(sa[i], sb[i]), sd[i]);

            // In-place zip (dst == b)
            @memcpy(sd, sb);
            try z.zip(T, sa, sd, sd, Z.vector);
            for (0..len) |i| try expectBits(T, Z.scalar(sa[i], sb[i]), sd[i]);

            // In-place zip (dst == a == b)
            @memcpy(sd, sa);
            try z.zip(T, sd, sd, sd, Z.vector);
            for (0..len) |i| try expectBits(T, Z.scalar(sa[i], sa[i]), sd[i]);
        }
    }
}

test "map and zip respect leading and trailing PROT_NONE guard pages across all 10 types" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const live_bytes = std.mem.alignForward(usize, 65536 + 64, page);

    const map_a = try std.posix.mmap(null, live_bytes + 2 * page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(map_a);
    const map_b = try std.posix.mmap(null, live_bytes + 2 * page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(map_b);
    const map_d = try std.posix.mmap(null, live_bytes + 2 * page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(map_d);

    try protect(map_a[page..][0..live_bytes], true);
    try protect(map_b[page..][0..live_bytes], true);
    try protect(map_d[page..][0..live_bytes], true);

    inline for (all_types) |T| {
        const guard_ptr: [*]T = @ptrCast(@alignCast(map_a.ptr));
        const live_a: []T = @ptrCast(@alignCast(map_a[page..][0..live_bytes]));
        const live_b: []T = @ptrCast(@alignCast(map_b[page..][0..live_bytes]));
        const live_d: []T = @ptrCast(@alignCast(map_d[page..][0..live_bytes]));
        try verifyProtNoneForType(T, guard_ptr, live_a, live_b, live_d);
    }
}

test "map and zip never write into a roomy PROT_READ suffix across all 10 types" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const rw_bytes = std.mem.alignForward(usize, 1025 * 8 + 64, page);

    // Layout: [PROT_NONE][rw_bytes: RW][page: PROT_READ][PROT_NONE]
    const mapping = try std.posix.mmap(null, rw_bytes + 3 * page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const rw_region = mapping[page..][0..rw_bytes];
    const ro_region = mapping[page + rw_bytes ..][0..page];
    try protect(rw_region, true);
    try protect(ro_region, true);
    @memset(ro_region, 0xa6);
    try protect(ro_region, false);

    const src_map = try std.posix.mmap(null, rw_bytes + 2 * page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(src_map);
    const rhs_map = try std.posix.mmap(null, rw_bytes + 2 * page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(rhs_map);
    try protect(src_map[page..][0..rw_bytes], true);
    try protect(rhs_map[page..][0..rw_bytes], true);

    inline for (all_types) |T| {
        const M = mapOp(T);
        const Z = zipOp(T);
        const dst_words: []T = @ptrCast(@alignCast(rw_region));
        const src_words: []T = @ptrCast(@alignCast(src_map[page..][0..rw_bytes]));
        const rhs_words: []T = @ptrCast(@alignCast(rhs_map[page..][0..rw_bytes]));
        const boundary = dst_words.len;

        const extra = [_]usize{ 255, 256, 257, 1023, 1024, 1025 };
        var lens: [130 + extra.len]usize = undefined;
        for (0..130) |i| lens[i] = i;
        for (extra, 0..) |l, i| lens[130 + i] = l;

        for (lens) |len| {
            const start = boundary - len;
            const dst = dst_words[start..boundary];
            const src = src_words[start..boundary];
            const rhs = rhs_words[start..boundary];
            for (src, 0..) |*v, i| v.* = sample(T, i, 3);
            for (rhs, 0..) |*v, i| v.* = sample(T, i, 4);

            std.mem.doNotOptimizeAway(dst.ptr);

            // Disjoint map ending flush against PROT_READ suffix
            try z.map(T, src, dst, M.vector);
            for (0..len) |i| try expectBits(T, M.scalar(src[i]), dst[i]);

            // In-place map ending flush against PROT_READ suffix
            @memcpy(dst, src);
            try z.map(T, dst, dst, M.vector);
            for (0..len) |i| try expectBits(T, M.scalar(src[i]), dst[i]);

            // Disjoint zip ending flush against PROT_READ suffix
            try z.zip(T, src, rhs, dst, Z.vector);
            for (0..len) |i| try expectBits(T, Z.scalar(src[i], rhs[i]), dst[i]);

            // In-place zip (dst == a, dst == b, dst == a == b) ending flush against PROT_READ suffix
            @memcpy(dst, src);
            try z.zip(T, dst, rhs, dst, Z.vector);
            for (0..len) |i| try expectBits(T, Z.scalar(src[i], rhs[i]), dst[i]);

            @memcpy(dst, rhs);
            try z.zip(T, src, dst, dst, Z.vector);
            for (0..len) |i| try expectBits(T, Z.scalar(src[i], rhs[i]), dst[i]);

            @memcpy(dst, src);
            try z.zip(T, dst, dst, dst, Z.vector);
            for (0..len) |i| try expectBits(T, Z.scalar(src[i], src[i]), dst[i]);
        }
        try std.testing.expect(std.mem.allEqual(u8, ro_region, 0xa6));
    }
}

test "map with tableLookup, tableLookup2, saturatingAbs, popCount, and byteSwap respects PROT_NONE guard pages" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const map_a = try std.posix.mmap(null, 3 * page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(map_a);
    const map_d = try std.posix.mmap(null, 3 * page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(map_d);
    try protect(map_a[page..][0..page], true);
    try protect(map_d[page..][0..page], true);

    const live_u8_a: []u8 = map_a[page..][0..page];
    const live_u8_d: []u8 = map_d[page..][0..page];
    inline for (.{ 8, 16, 32, 64 }) |N| {
        const D = z.Block(u8, .{ .fixed = N });
        const iota = std.simd.iota(u8, N);
        const tab1: D.V = iota *% D.splat(5) +% D.splat(3);
        const tab2: D.V = iota *% D.splat(7) +% D.splat(11);
        for (1..N) |len| {
            const tail = D.Tail{ .offset = 0, .len = len };
            for ([_]usize{ 0, live_u8_a.len - len }) |start| {
                const sa = live_u8_a[start .. start + len];
                const sd = live_u8_d[start .. start + len];
                for (sa, 0..) |*x, i| x.* = @truncate(i *% 19 +% 7);
                const idx = tail.loadOr(sa, 0xff);
                tail.store(sd, D.tableLookup(tab1, idx));
                for (sa, sd) |x, y| {
                    const exp: u8 = if (x < N) @as([N]u8, tab1)[x] else 0;
                    try std.testing.expectEqual(exp, y);
                }
                tail.store(sd, D.tableLookup2(tab1, tab2, idx));
                for (sa, sd) |x, y| {
                    const exp: u8 = if (x < N) @as([N]u8, tab1)[x] else if (x < 2 * N) @as([N]u8, tab2)[x - N] else 0;
                    try std.testing.expectEqual(exp, y);
                }
            }
        }
        for ([_]usize{ 0, live_u8_a.len - N }) |start| {
            const sa = live_u8_a[start .. start + N];
            const sd = live_u8_d[start .. start + N];
            for (sa, 0..) |*x, i| x.* = @truncate(i *% 19 +% 7);
            const idx = D.load(sa);
            D.store(sd, D.tableLookup(tab1, idx));
            for (sa, sd) |x, y| try std.testing.expectEqual(if (x < N) @as([N]u8, tab1)[x] else 0, y);
            D.store(sd, D.tableLookup2(tab1, tab2, idx));
            for (sa, sd) |x, y| try std.testing.expectEqual(if (x < N) @as([N]u8, tab1)[x] else if (x < 2 * N) @as([N]u8, tab2)[x - N] else 0, y);
        }
    }

    inline for (.{ i8, i16, i32, i64 }) |T| {
        const U = @Int(.unsigned, @bitSizeOf(T));
        const live_a: []T = @ptrCast(@alignCast(map_a[page..][0..page]));
        const live_d: []T = @ptrCast(@alignCast(map_d[page..][0..page]));
        const BitOps = struct {
            fn satAbs(comptime D: type, v: D.V) D.V {
                return D.saturatingAbs(v);
            }
            fn pop(comptime D: type, v: D.V) D.V {
                return D.popCount(v);
            }
            fn bswap(comptime D: type, v: D.V) D.V {
                return D.byteSwap(v);
            }
        };
        for ([_]usize{ 0, 1, 3, 4, 7, 8, 15, 16, 31, 32, 33, 65 }) |len| {
            for ([_]usize{ 0, live_a.len - len }) |start| {
                const sa = live_a[start .. start + len];
                const sd = live_d[start .. start + len];
                for (sa, 0..) |*x, i| {
                    x.* = if (i % 4 == 0) std.math.minInt(T) else @bitCast(@as(U, @truncate(i *% 0x9e37_79b9_7f4a_7c15)));
                }
                try z.map(T, sa, sd, BitOps.satAbs);
                for (sa, sd) |x, y| {
                    const exp: T = if (x == std.math.minInt(T)) std.math.maxInt(T) else if (x < 0) -x else x;
                    try std.testing.expectEqual(exp, y);
                }
                try z.map(T, sa, sd, BitOps.pop);
                for (sa, sd) |x, y| try std.testing.expectEqual(@as(T, @popCount(@as(U, @bitCast(x)))), y);
                try z.map(T, sa, sd, BitOps.bswap);
                for (sa, sd) |x, y| try std.testing.expectEqual(@byteSwap(x), y);
            }
        }
    }
}
