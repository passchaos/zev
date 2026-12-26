const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

fn elemPattern(comptime T: type, i: usize) @Int(.unsigned, @bitSizeOf(T)) {
    if (comptime T == f32) {
        if (i % 5 == 0) return 0x8000_0000;
        return @as(u32, @intCast(i + 1)) *% 0x9e37_79b9;
    }
    if (comptime T == f64) {
        if (i % 5 == 0) return 0x8000_0000_0000_0000;
        return @as(u64, @intCast(i + 1)) *% 0x9e37_79b9_7f4a_7c15;
    }
    return @truncate(@as(u64, @intCast(i + 1)) *% 0x5f68_2210_9372_9ca1 +% 0x3d);
}

fn expectBits(comptime T: type, got: T, want: T) !void {
    const U = @Int(.unsigned, @bitSizeOf(T));
    try std.testing.expectEqual(@as(U, @bitCast(want)), @as(U, @bitCast(got)));
}

fn Runtime(comptime T: type, comptime N: usize) type {
    const D = z.Block(T, .{ .fixed = N });
    return struct {
        noinline fn gather(src: []const T, indices: D.Indices, active: D.Mask, fill: T) D.V {
            return D.gather(src, indices, active, fill);
        }
        noinline fn gatherNarrow(src: []const T, indices: @Vector(N, u32), active: D.Mask, fill: T) D.V {
            return D.gatherAvx2(src, indices, active, fill);
        }
        noinline fn scatter(dst: []T, indices: D.Indices, active: D.Mask, value: D.V) void {
            D.scatter(dst, indices, active, value);
        }
    };
}

/// Every active lane reads the element flush against the trailing PROT_NONE
/// page while the other lanes carry unusable offsets, so any speculative
/// dereference of an inactive lane would fault.
fn checkGather(comptime T: type, comptime N: usize, live: []u8, page: usize) !void {
    const U = @Int(.unsigned, @bitSizeOf(T));
    const D = z.Block(T, .{ .fixed = N });
    const R = Runtime(T, N);
    const elems = page / @sizeOf(T);
    const all: []T = @ptrCast(@alignCast(live));
    for (all, 0..) |*slot, i| slot.* = @bitCast(elemPattern(T, i));

    const fill: T = @bitCast(@as(U, @truncate(@as(u64, 0xa55a_a55a_5aa5_5aa5))));
    const last = all[elems - 1];

    // 1. All lanes active on the single trailing element.
    {
        const src = all[elems - 1 ..];
        const got: [N]T = R.gather(src, @splat(@as(usize, 0)), D.Mask.splat(true), fill);
        for (got) |value| try expectBits(T, value, last);
    }

    // 2. No lane active: unusable offsets stay untouched and fill survives.
    {
        const src = all[0..@min(elems, N)];
        const got: [N]T = R.gather(src, @splat(std.math.maxInt(usize)), D.Mask.splat(false), fill);
        for (got) |value| try expectBits(T, value, fill);
    }

    // 3. Alternating active lanes at the trailing element plus inactive maxima.
    {
        const src = all[elems - 1 ..];
        var offsets: [N]usize = undefined;
        var bits: u64 = 0;
        for (0..N) |i| {
            if (i % 2 == 0) {
                offsets[i] = 0;
                bits |= @as(u64, 1) << @intCast(i);
            } else {
                offsets[i] = std.math.maxInt(usize);
            }
        }
        const got: [N]T = R.gather(src, offsets, D.Mask.fromBits(bits), fill);
        for (got, 0..) |value, i| try expectBits(T, value, if (i % 2 == 0) last else fill);
    }

    // 4. Whole-slice reads anchored at the leading edge of the live page.
    {
        const src = all[0..N];
        var offsets: [N]usize = undefined;
        for (0..N) |i| offsets[i] = N - 1 - i;
        const got: [N]T = R.gather(src, offsets, D.Mask.splat(true), fill);
        for (got, 0..) |value, i| try expectBits(T, value, all[N - 1 - i]);
    }
}

/// The explicit 32-bit offset entry must keep the same guard-page contract.
fn checkNarrowGather(comptime T: type, comptime N: usize, live: []u8, page: usize) !void {
    const U = @Int(.unsigned, @bitSizeOf(T));
    const D = z.Block(T, .{ .fixed = N });
    const R = Runtime(T, N);
    const elems = page / @sizeOf(T);
    const all: []T = @ptrCast(@alignCast(live));
    const fill: T = @bitCast(@as(U, @truncate(@as(u64, 0xa55a_a55a_5aa5_5aa5))));

    // Alternating live lanes read the trailing element; the rest stay inactive
    // with offsets that would fault if they ever reached the memory unit.
    {
        const src = all[elems - 1 ..];
        var offsets: [N]u32 = @splat(std.math.maxInt(u32));
        var bits: u64 = 0;
        for (0..N) |i| {
            if (i % 2 == 0) {
                offsets[i] = 0;
                bits |= @as(u64, 1) << @intCast(i);
            }
        }
        const got: [N]T = R.gatherNarrow(src, offsets, D.Mask.fromBits(bits), fill);
        for (got, 0..) |value, i| try expectBits(T, value, if (i % 2 == 0) all[elems - 1] else fill);
    }
    // Every lane inactive: no address forms at all.
    {
        const src = all[0..@min(elems, N)];
        const got: [N]T = R.gatherNarrow(src, @splat(std.math.maxInt(u32)), D.Mask.splat(false), fill);
        for (got) |value| try expectBits(T, value, fill);
    }
}

/// The ordered scatter writes exactly the trailing lanes of the live page.
fn checkScatter(comptime T: type, comptime N: usize, live: []u8, page: usize) !void {
    const U = @Int(.unsigned, @bitSizeOf(T));
    const D = z.Block(T, .{ .fixed = N });
    const R = Runtime(T, N);
    const elems = page / @sizeOf(T);
    const all: []T = @ptrCast(@alignCast(live));
    const sentinel: T = @bitCast(@as(U, @truncate(@as(u64, 0xa6a6_a6a6_a6a6_a6a6))));

    var values: [N]U = undefined;
    for (&values, 0..) |*slot, i| slot.* = elemPattern(T, i + 400);
    const value: D.V = @bitCast(values);

    // 1. Identity positions on the last N elements of the live page.
    {
        @memset(all[elems - N ..], sentinel);
        var offsets: [N]usize = undefined;
        for (0..N) |i| offsets[i] = i;
        R.scatter(all[elems - N ..], offsets, D.Mask.splat(true), value);
        for (values, 0..) |want, i| try expectBits(T, all[elems - N + i], @as(T, @bitCast(want)));
    }

    // 2. Reversed positions with an inactive lane pointing outside the slice:
    //    only the selected lanes are written and later lanes win on repeats.
    {
        @memset(all[elems - N ..], sentinel);
        var offsets: [N]usize = undefined;
        var bits: u64 = 0;
        for (0..N) |i| {
            if (i % 2 == 0) {
                offsets[i] = N - 1 - i;
                bits |= @as(u64, 1) << @intCast(i);
            } else {
                offsets[i] = std.math.maxInt(usize);
            }
        }
        R.scatter(all[elems - N ..], offsets, D.Mask.fromBits(bits), value);
        for (0..N) |i| {
            const want = if (i % 2 == 0) @as(T, @bitCast(values[i])) else sentinel;
            try expectBits(T, all[elems - N + (N - 1 - i)], want);
        }
    }
}

test "gather and scatter stay inside leading and trailing PROT_NONE pages" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 4, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const live = mapping[page..][0..page];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(live.ptr)), page, .{ .READ = true, .WRITE = true }));

    inline for (.{ u8, i8, u16, i16, u32, i32, f32, u64, i64, f64 }) |T| {
        inline for (.{ 4, 8, 16 }) |N| {
            if (comptime N * @sizeOf(T) <= 64) {
                try checkGather(T, N, live, page);
                try checkScatter(T, N, live, page);
            }
        }
    }
    try checkGather(f32, 4, live, page);
    try checkGather(f64, 2, live, page);
    try checkGather(u64, 4, live, page);
    try checkGather(u32, 16, live, page);

    // The explicit 32-bit offset entry is only instantiated where VPGATHER
    // exists, so the portable profiles keep their existing coverage.
    inline for (.{ u32, i32, f32, u64, i64, f64 }) |T| {
        inline for (.{ 2, 4, 8, 16 }) |N| {
            if (comptime z.Block(T, .{ .fixed = N }).gather_avx2_supported and N * @sizeOf(T) <= 64)
                try checkNarrowGather(T, N, live, page);
        }
    }
}
