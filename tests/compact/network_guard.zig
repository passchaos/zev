//! Exact-prefix guard pages for the target-neutral compact/expand network.
//!
//! The network is the last backend before the per-lane fallback, so this matrix
//! covers every element type and lane count Zev exposes. Shapes that an earlier
//! SSSE3/AVX2 backend owns still run through their own path, so the same pages
//! keep guarding those too.

const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

const types = [_]type{ u8, i8, u16, i16, u32, i32, u64, i64, f32, f64 };
const lanes = [_]usize{ 1, 2, 4, 8, 16, 32, 64 };

fn Word(comptime T: type) type {
    return std.meta.Int(.unsigned, @bitSizeOf(T));
}

fn corpus(comptime T: type, comptime N: usize) [N]Word(T) {
    var words: [N]Word(T) = undefined;
    for (&words, 0..) |*word, lane| {
        const mixed = 0x9e37_79b9_7f4a_7c15 *% (@as(u64, lane) +% 0x1234_5678_9abc_def0);
        word.* = @truncate(switch (lane % 4) {
            0 => 0,
            1 => std.math.maxInt(Word(T)),
            2 => mixed,
            else => mixed ^ 0x8000_0000_0000_0001,
        });
    }
    return words;
}

fn fillBits(comptime T: type) Word(T) {
    return @truncate(0x7fc0_0001_dead_beef);
}

fn maskList(comptime N: usize, storage: *[512]u8) []const u8 {
    const BitsN = @Int(.unsigned, N);
    if (N <= 8) {
        for (0..(@as(usize, 1) << @intCast(N))) |bits| storage[bits] = @intCast(bits);
        return storage[0 .. @as(usize, 1) << @intCast(N)];
    }
    var count: usize = 0;
    const highest: BitsN = @as(BitsN, 1) << (N - 1);
    for ([_]BitsN{ 0, 1, 2, 3, 5, highest, highest | 1, ~@as(BitsN, 0), ~@as(BitsN, 0) - 1, ~highest }) |bits| {
        storage[count] = @truncate(bits);
        count += 1;
    }
    // Rotated low-bit prefixes reach every population count at several offsets.
    for (1..@min(N, 20)) |width| {
        const low: BitsN = (@as(BitsN, 1) << @as(std.math.Log2Int(BitsN), @intCast(width))) - 1;
        for ([_]usize{ 0, 1, N / 3, N / 2 }) |start| {
            storage[count] = @truncate(std.math.rotl(BitsN, low, @as(std.math.Log2Int(BitsN), @intCast(start % N))));
            count += 1;
        }
        // Same population count at the top of the vector.
        const top: BitsN = low << @as(std.math.Log2Int(BitsN), @intCast(N - width));
        storage[count] = @truncate(top);
        count += 1;
    }
    for ([_]BitsN{ @truncate(0xf00f_9669_c33c_a55a), @truncate(0x5555_5555_5555_5555), @truncate(0xaaaa_aaaa_aaaa_aaaa) }) |bits| {
        storage[count] = @truncate(bits);
        count += 1;
    }
    return storage[0..count];
}

fn checkShape(comptime T: type, comptime N: usize, mapping: []align(std.heap.page_size_min) u8, page: usize, bits: @Int(.unsigned, N)) !void {
    const D = z.Block(T, .{ .fixed = N });
    const U = Word(T);
    const page_elems = page / @sizeOf(T);
    const cells: []U = @ptrCast(@alignCast(mapping));
    const sentinel: U = switch (@bitSizeOf(T)) {
        8 => 0xa5,
        16 => 0xa55a,
        32 => 0xa55a_5aa5,
        64 => 0xa55a_5aa5_c33c_3cc3,
        else => unreachable,
    };
    const input_bits = corpus(T, N);
    const input: D.V = @bitCast(input_bits);
    const mask = D.Mask.fromBits(bits);
    const fill: T = @bitCast(fillBits(T));
    const count: usize = @popCount(bits);

    var expected: [N]U = @splat(0);
    var expanded: [N]U = @splat(fillBits(T));
    var rank: usize = 0;
    for (0..N) |lane| {
        const bit: @Int(.unsigned, N) = @as(@Int(.unsigned, N), 1) << @intCast(lane);
        if (bits & bit == 0) continue;
        expected[rank] = input_bits[lane];
        expanded[lane] = input_bits[rank];
        rank += 1;
    }
    try std.testing.expectEqual(count, rank);
    try std.testing.expectEqual(expected, @as([N]U, @bitCast(D.compress(mask, input))));
    try std.testing.expectEqual(expanded, @as([N]U, @bitCast(D.expand(mask, input, fill))));

    // Page 1 is RW and page 2 is read-only, so a roomy destination whose written
    // prefix ends at the RW page boundary faults on any store past `count`.
    const edge = 2 * page_elems;
    const roomy = cells[edge - count ..][0..N];
    if (count != 0) @memset(cells[edge - count .. edge], ~sentinel);
    cells[edge - count - 1] = sentinel;
    try std.testing.expectEqual(count, D.compressStore(@ptrCast(roomy), mask, input));
    try std.testing.expectEqualSlices(U, expected[0..count], roomy[0..count]);
    try std.testing.expectEqual(sentinel, cells[edge - count - 1]);

    // A destination that starts right after the leading PROT_NONE page.
    const lead = cells[page_elems..][0..N];
    @memset(lead, sentinel);
    try std.testing.expectEqual(count, D.compressStore(@ptrCast(lead), mask, input));
    try std.testing.expectEqualSlices(U, expected[0..count], lead[0..count]);
    for (lead[count..]) |word| try std.testing.expectEqual(sentinel, word);

    // Page 3 is RW and page 4 is PROT_NONE: the dense source ends at the page
    // boundary while the declared slice length is `N`, so any read past `count`
    // faults. The identical prefix at the start of page 1 has PROT_NONE before it.
    const tail_edge = 4 * page_elems;
    @memcpy(cells[page_elems..][0..count], input_bits[0..count]);
    @memcpy(cells[tail_edge - count ..][0..count], input_bits[0..count]);
    const tail = cells[tail_edge - count ..][0..N];
    const short = cells[tail_edge - count ..][0..count];
    for ([_][]U{ lead, tail, short }) |source| {
        const typed: []const T = @ptrCast(source);
        std.mem.doNotOptimizeAway(typed.ptr);
        const loaded: [N]U = @bitCast(D.expandLoad(typed, mask, fill));
        try std.testing.expectEqual(expanded, loaded);
    }

    // An empty mask never dereferences the source or a zero-length destination.
    var empty_storage: [N]U = @splat(sentinel);
    try std.testing.expectEqual(@as(usize, 0), D.compressStore(@as([*]T, @ptrCast(&empty_storage))[0..0], D.Mask.fromBits(0), input));
    const empty_source: []const T = @ptrCast(cells[tail_edge..][0..0]);
    std.mem.doNotOptimizeAway(empty_source.ptr);
    try std.testing.expectEqual(@as([N]U, @splat(fillBits(T))), @as([N]U, @bitCast(D.expandLoad(empty_source, D.Mask.fromBits(0), fill))));
}

test "compact network exact prefix stores and loads respect PROT_NONE and read-only edges" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 5, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    // Page 0 PROT_NONE, page 1 RW, page 2 read-only, page 3 RW, page 4 PROT_NONE.
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(mapping.ptr + page)), page, .{ .READ = true, .WRITE = true }));
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(mapping.ptr + 2 * page)), page, .{ .READ = true }));
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(mapping.ptr + 3 * page)), page, .{ .READ = true, .WRITE = true }));

    inline for (types) |T| {
        inline for (lanes) |N| {
            if (comptime @sizeOf(T) * N <= 512) {
                var storage: [512]u8 = undefined;
                for (maskList(N, &storage)) |bits| {
                    try checkShape(T, N, mapping, page, @truncate(bits));
                }
            }
        }
    }
}
