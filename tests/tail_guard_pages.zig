const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

fn fillPattern(comptime T: type) @Int(.unsigned, @bitSizeOf(T)) {
    if (comptime T == f32) return 0x7fc1_2345;
    if (comptime T == f64) return 0x7ff8_1234_5678_9abc;
    return @truncate(@as(u64, 0xdead_beef_cafe_babe));
}

fn elemPattern(comptime T: type, i: usize) @Int(.unsigned, @bitSizeOf(T)) {
    if (comptime T == f32) {
        if (i % 7 == 0) return 0x8000_0000;
        if (i % 7 == 1) return 0x7f80_0001;
        return @as(u32, @intCast(i + 1)) *% 0x9e37_79b9;
    }
    if (comptime T == f64) {
        if (i % 7 == 0) return 0x8000_0000_0000_0000;
        if (i % 7 == 1) return 0x7ff0_0000_0000_0001;
        return @as(u64, @intCast(i + 1)) *% 0x9e37_79b9_7f4a_7c15;
    }
    return @truncate(@as(u64, @intCast(i + 1)) *% 0x5f68_2210_9372_9ca1 +% 0x3d);
}

fn Runtime(comptime T: type, comptime N: usize) type {
    const D = z.Block(T, .{ .fixed = N });
    return struct {
        noinline fn loadOr(src: []const T, offset: usize, len: usize, fill: T) D.V {
            const t: D.Tail = .{ .offset = offset, .len = len };
            return t.loadOr(src, fill);
        }
        noinline fn store(dst: []T, offset: usize, len: usize, value: D.V) void {
            const t: D.Tail = .{ .offset = offset, .len = len };
            t.store(dst, value);
        }
        noinline fn streamCopy(src: []const T, dst: []T, fill: T) void {
            var chunks = D.chunks(src.len);
            while (chunks.full()) |chunk| chunk.store(dst, chunk.load(src));
            if (chunks.tail()) |tail| tail.store(dst, tail.loadOr(src, fill));
        }
        noinline fn storeWithInsert(dst: []T, value: D.V, pos: usize, ins: T) void {
            D.storeWithInsert(dst, value, pos, ins);
        }
    };
}

fn checkProtectedEdges(comptime T: type, comptime N: usize, src_page: []u8, dst_page: []u8, page: usize) !void {
    const U = @Int(.unsigned, @bitSizeOf(T));
    const D = z.Block(T, .{ .fixed = N });
    const R = Runtime(T, N);
    const elems = page / @sizeOf(T);
    const src_all: []T = @ptrCast(@alignCast(src_page));
    const dst_all: []T = @ptrCast(@alignCast(dst_page));
    const sentinel_bits: U = @truncate(@as(u64, 0xa55a_a55a_5aa5_5aa5));
    const sentinel: T = @bitCast(sentinel_bits);
    const fill_bits: U = fillPattern(T);
    const fill: T = @bitCast(fill_bits);

    for (src_all, 0..) |*slot, i| slot.* = @bitCast(elemPattern(T, i));
    var vec_bits: [N]U = undefined;
    for (&vec_bits, 0..) |*slot, i| slot.* = elemPattern(T, i + 100);
    const val: D.V = @bitCast(vec_bits);

    // Every tail length 1..N-1 at leading PROT_NONE (offset 0) AND every
    // page-edge offset in [page - 64 .. page] up to trailing PROT_NONE.
    const edge_start_elem = (page - 64) / @sizeOf(T);
    for (1..N) |len| {
        // 1. Flush against leading PROT_NONE (both offset=0 slice and non-zero Tail.offset).
        {
            const s = src_all[0..len];
            std.mem.doNotOptimizeAway(s.ptr);
            const got: [N]U = @bitCast(R.loadOr(s, 0, len, fill));
            for (0..N) |i| {
                try std.testing.expectEqual(if (i < len) @as(U, @bitCast(s[i])) else fill_bits, got[i]);
            }

            @memset(dst_all[0 .. len + 4], sentinel);
            const d = dst_all[0..len];
            std.mem.doNotOptimizeAway(d.ptr);
            R.store(d, 0, len, val);
            for (0..len) |i| try std.testing.expectEqual(vec_bits[i], @as(U, @bitCast(d[i])));
            for (len..len + 4) |i| try std.testing.expectEqual(sentinel_bits, @as(U, @bitCast(dst_all[i])));
        }

        // 2. Every element-aligned offset in the final 64 bytes of the page,
        //    including flush against trailing PROT_NONE (off + len == elems).
        var off = edge_start_elem;
        while (off + len <= elems) : (off += 1) {
            const s = src_all[off..][0..len];
            std.mem.doNotOptimizeAway(s.ptr);
            const got: [N]U = @bitCast(R.loadOr(s, 0, len, fill));
            for (0..N) |i| {
                try std.testing.expectEqual(if (i < len) @as(U, @bitCast(s[i])) else fill_bits, got[i]);
            }

            // Also exercise non-zero Tail.offset at the page edge.
            const base = off - 1;
            const s_rel = src_all[base..][0 .. len + 1];
            const got_rel: [N]U = @bitCast(R.loadOr(s_rel, 1, len, fill));
            for (0..N) |i| {
                try std.testing.expectEqual(if (i < len) @as(U, @bitCast(s[i])) else fill_bits, got_rel[i]);
            }

            // Store at page-edge offset with sentinels before and (when room exists) after.
            const clear_lo = off - 2;
            const clear_hi = @min(elems, off + len + 2);
            @memset(dst_all[clear_lo..clear_hi], sentinel);
            const d = dst_all[off..][0..len];
            std.mem.doNotOptimizeAway(d.ptr);
            R.store(d, 0, len, val);
            for (clear_lo..off) |i| try std.testing.expectEqual(sentinel_bits, @as(U, @bitCast(dst_all[i])));
            for (0..len) |i| try std.testing.expectEqual(vec_bits[i], @as(U, @bitCast(dst_all[off + i])));
            for (off + len..clear_hi) |i| try std.testing.expectEqual(sentinel_bits, @as(U, @bitCast(dst_all[i])));
        }
    }

    // 3. Full chunks() streaming loop flush against leading and trailing PROT_NONE.
    for (1..2 * N + 4) |total| {
        for ([_]usize{ 0, elems - total }) |start| {
            const s = src_all[start..][0..total];
            const d = dst_all[start..][0..total];
            if (start > 0) dst_all[start - 1] = sentinel;
            if (start + total < elems) dst_all[start + total] = sentinel;
            @memset(d, sentinel);
            std.mem.doNotOptimizeAway(s.ptr);
            std.mem.doNotOptimizeAway(d.ptr);
            R.streamCopy(s, d, fill);
            for (0..total) |i| try std.testing.expectEqual(@as(U, @bitCast(s[i])), @as(U, @bitCast(d[i])));
            if (start > 0) try std.testing.expectEqual(sentinel_bits, @as(U, @bitCast(dst_all[start - 1])));
            if (start + total < elems) try std.testing.expectEqual(sentinel_bits, @as(U, @bitCast(dst_all[start + total])));
        }
    }
}

test "Tail loadOr and store never cross leading or trailing PROT_NONE across every length and page-edge offset" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 5, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const src_page = mapping[page..][0..page];
    const dst_page = mapping[3 * page ..][0..page];
    for ([_][]u8{ src_page, dst_page }) |live| {
        try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(live.ptr)), page, .{ .READ = true, .WRITE = true }));
    }

    inline for (.{ u8, i8, u16, i16, u32, i32, f32, u64, i64, f64 }) |T| {
        try checkProtectedEdges(T, 16 / @sizeOf(T), src_page, dst_page, page);
        try checkProtectedEdges(T, 32 / @sizeOf(T), src_page, dst_page, page);
    }
    inline for (.{ u8, u16, u32, u64 }) |T| {
        try checkProtectedEdges(T, 64 / @sizeOf(T), src_page, dst_page, page);
    }
    try checkProtectedEdges(u8, 8, src_page, dst_page, page);
    try checkProtectedEdges(u16, 4, src_page, dst_page, page);
}

fn checkReadOnlySuffix(comptime T: type, comptime N: usize, rw_ro: []u8, page: usize) !void {
    const U = @Int(.unsigned, @bitSizeOf(T));
    const D = z.Block(T, .{ .fixed = N });
    const R = Runtime(T, N);
    const sentinel_bits: U = @truncate(@as(u64, 0xa6a6_a6a6_a6a6_a6a6));
    const words: []U = @ptrCast(@alignCast(rw_ro));
    const boundary = page / @sizeOf(T);

    var vec_bits: [N]U = undefined;
    for (&vec_bits, 0..) |*slot, i| slot.* = elemPattern(T, i + 200);
    const val: D.V = @bitCast(vec_bits);

    for (1..N) |len| {
        // Place the exact end of the tail write at the RW | RO page boundary,
        // while supplying a roomy slice extending into the read-only page.
        const start = boundary - len;
        @memset(words[start - 4 .. boundary], sentinel_bits);
        const dst: []T = @ptrCast(words[start..][0 .. N + 4]);
        std.mem.doNotOptimizeAway(dst.ptr);
        R.store(dst, 0, len, val);
        for (start - 4..start) |i| try std.testing.expectEqual(sentinel_bits, words[i]);
        for (0..len) |i| try std.testing.expectEqual(vec_bits[i], words[start + i]);
        for (boundary..boundary + N + 4) |i| try std.testing.expectEqual(sentinel_bits, words[i]);

        // Also verify non-zero Tail.offset ending right at the RW | RO boundary.
        const rel_base = start - 3;
        @memset(words[rel_base - 2 .. boundary], sentinel_bits);
        const dst_rel: []T = @ptrCast(words[rel_base..][0 .. N + 7]);
        std.mem.doNotOptimizeAway(dst_rel.ptr);
        R.store(dst_rel, 3, len, val);
        for (rel_base - 2..start) |i| try std.testing.expectEqual(sentinel_bits, words[i]);
        for (0..len) |i| try std.testing.expectEqual(vec_bits[i], words[start + i]);
        for (boundary..boundary + N + 4) |i| try std.testing.expectEqual(sentinel_bits, words[i]);
    }
}

test "Tail store never writes into a roomy read-only suffix across all 10 types and widths" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 4, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const live = mapping[page..][0 .. 2 * page];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(live.ptr)), 2 * page, .{ .READ = true, .WRITE = true }));
    @memset(live, 0xa6);
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(live[page..].ptr)), page, .{ .READ = true }));

    inline for (.{ u8, i8, u16, i16, u32, i32, f32, u64, i64, f64 }) |T| {
        try checkReadOnlySuffix(T, 16 / @sizeOf(T), live, page);
        try checkReadOnlySuffix(T, 32 / @sizeOf(T), live, page);
    }
    inline for (.{ u8, u16, u32, u64 }) |T| {
        try checkReadOnlySuffix(T, 64 / @sizeOf(T), live, page);
    }
}

noinline fn checkStoreWithInsertEdges(
    comptime T: type,
    comptime N: usize,
    dst_page: []u8,
    rw_ro: []u8,
    page: usize,
) !void {
    const U = @Int(.unsigned, @bitSizeOf(T));
    const D = z.Block(T, .{ .fixed = N });
    const R = Runtime(T, N);
    const elems = page / @sizeOf(T);
    const dst_all: []T = @ptrCast(@alignCast(dst_page));
    const rw_ro_words: []U = @ptrCast(@alignCast(rw_ro));
    const sentinel_bits: U = @truncate(@as(u64, 0xa55a_a55a_5aa5_5aa5));
    const sentinel: T = @bitCast(sentinel_bits);
    const ro_sentinel: U = @truncate(@as(u64, 0xa6a6_a6a6_a6a6_a6a6));

    var vec_bits: [N]U = undefined;
    for (&vec_bits, 0..) |*slot, i| slot.* = elemPattern(T, i + 1);
    std.mem.doNotOptimizeAway(&vec_bits);
    const val: D.V = @bitCast(vec_bits);
    const ins_bits: U = fillPattern(T);
    const ins: T = @bitCast(ins_bits);

    var max_pos: usize = N + 1;
    std.mem.doNotOptimizeAway(&max_pos);
    for (0..max_pos) |pos| {
        // 1. Leading PROT_NONE (start = 0) and trailing PROT_NONE (start = elems - (N + 1)).
        for ([_]usize{ 0, 1, elems - (N + 1), elems - (N + 2) }) |start| {
            const clear_lo = start -| 2;
            const clear_hi = @min(elems, start + N + 3);
            @memset(dst_all[clear_lo..clear_hi], sentinel);
            const slice = dst_all[start..][0 .. N + 1];
            std.mem.doNotOptimizeAway(slice.ptr);
            R.storeWithInsert(slice, val, pos, ins);
            for (clear_lo..start) |i| try std.testing.expectEqual(sentinel_bits, @as(U, @bitCast(dst_all[i])));
            for (0..N + 1) |j| {
                const exp = if (j == pos) ins_bits else vec_bits[j - @intFromBool(j > pos)];
                try std.testing.expectEqual(exp, @as(U, @bitCast(slice[j])));
            }
            for (start + N + 1..clear_hi) |i| try std.testing.expectEqual(sentinel_bits, @as(U, @bitCast(dst_all[i])));
        }

        // 2. Roomy PROT_READ suffix: N + 1 elements end right at the RW | RO boundary,
        //    while dst slice has length 2 * N + 2 extending into the PROT_READ page.
        const boundary = page / @sizeOf(T);
        const start = boundary - (N + 1);
        @memset(rw_ro_words[start - 2 .. boundary], ro_sentinel);
        const roomy: []T = @ptrCast(rw_ro_words[start..][0 .. 2 * N + 2]);
        std.mem.doNotOptimizeAway(roomy.ptr);
        R.storeWithInsert(roomy, val, pos, ins);
        for (start - 2..start) |i| try std.testing.expectEqual(ro_sentinel, rw_ro_words[i]);
        for (0..N + 1) |j| {
            const exp = if (j == pos) ins_bits else vec_bits[j - @intFromBool(j > pos)];
            try std.testing.expectEqual(exp, rw_ro_words[start + j]);
        }
        for (boundary..boundary + N + 1) |i| try std.testing.expectEqual(ro_sentinel, rw_ro_words[i]);
    }
}

test "Block storeWithInsert never crosses leading/trailing PROT_NONE or roomy PROT_READ suffix across all 10 types and positions" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 6, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const dst_page = mapping[page..][0..page];
    const rw_ro = mapping[3 * page ..][0 .. 2 * page];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(dst_page.ptr)), page, .{ .READ = true, .WRITE = true }));
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(rw_ro.ptr)), 2 * page, .{ .READ = true, .WRITE = true }));
    @memset(rw_ro, 0xa6);
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(rw_ro[page..].ptr)), page, .{ .READ = true }));

    inline for (.{ u8, i8, u16, i16, u32, i32, f32, u64, i64, f64 }) |T| {
        try checkStoreWithInsertEdges(T, 2, dst_page, rw_ro, page);
        try checkStoreWithInsertEdges(T, 16 / @sizeOf(T), dst_page, rw_ro, page);
        try checkStoreWithInsertEdges(T, 32 / @sizeOf(T), dst_page, rw_ro, page);
        try checkStoreWithInsertEdges(T, 64 / @sizeOf(T), dst_page, rw_ro, page);
    }
    try checkStoreWithInsertEdges(u8, 8, dst_page, rw_ro, page);
    try checkStoreWithInsertEdges(i8, 8, dst_page, rw_ro, page);
    try checkStoreWithInsertEdges(u16, 4, dst_page, rw_ro, page);
    try checkStoreWithInsertEdges(i16, 4, dst_page, rw_ro, page);
}
