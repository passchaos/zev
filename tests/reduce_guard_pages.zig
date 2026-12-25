const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

const max_length = 4097;

// Deliberately use round-by-round scratch reduction, not the implementation's
// recursive power-of-two split or its fixed-width leaves.
fn referenceTree(comptime T: type, comptime Acc: type, src: []const T, comptime overflow: z.Overflow) Acc {
    @setFloatMode(.strict);
    if (src.len == 0) return 0;
    var scratch: [max_length]Acc = undefined;
    if (@typeInfo(Acc) == .int) {
        for (src, 0..) |value, i| scratch[i] = @intCast(value);
    } else {
        @memcpy(scratch[0..src.len], src);
    }
    var len = src.len;
    while (len > 1) {
        const pairs = len / 2;
        for (0..pairs) |i| scratch[i] = if (@typeInfo(Acc) == .int)
            switch (overflow) {
                .checked => scratch[2 * i] + scratch[2 * i + 1],
                .wrapping => scratch[2 * i] +% scratch[2 * i + 1],
                .saturating => scratch[2 * i] +| scratch[2 * i + 1],
            }
        else
            scratch[2 * i] + scratch[2 * i + 1];
        if (len % 2 != 0) scratch[pairs] = scratch[len - 1];
        len = pairs + len % 2;
    }
    return scratch[0];
}

fn referenceOrdered(comptime T: type, comptime Acc: type, src: []const T, comptime overflow: z.Overflow) Acc {
    var acc: Acc = 0;
    for (src) |value| {
        const x: Acc = @intCast(value);
        acc = switch (overflow) {
            .checked => acc + x,
            .wrapping => acc +% x,
            .saturating => acc +| x,
        };
    }
    return acc;
}

fn expectTree(comptime T: type, comptime Acc: type, src: []const T, comptime overflow: z.Overflow) !void {
    const Bits = @Int(.unsigned, @bitSizeOf(Acc));
    const expected: Bits = @bitCast(referenceTree(T, Acc, src, overflow));
    std.mem.doNotOptimizeAway(src.ptr);
    const actual: Bits = @bitCast(if (@typeInfo(Acc) == .int)
        z.sumTreeAs(T, Acc, src, overflow)
    else
        z.sumTree(T, src));
    if (expected != actual) std.debug.print("protected sumTree {s}->{s} length={d} address=0x{x} expected=0x{x} actual=0x{x}\n", .{
        @typeName(T), @typeName(Acc), src.len, @intFromPtr(src.ptr), expected, actual,
    });
    try std.testing.expectEqual(expected, actual);
    if (@typeInfo(Acc) == .int) {
        const exp_ord: Bits = @bitCast(referenceOrdered(T, Acc, src, overflow));
        const ordered: Bits = @bitCast(z.sumOrderedAs(T, Acc, src, overflow));
        try std.testing.expectEqual(exp_ord, ordered);
    }
}

fn fill(comptime T: type, comptime Acc: type, src: []T, pattern_index: usize, comptime overflow: z.Overflow) void {
    if (@typeInfo(Acc) == .int) {
        if (overflow == .wrapping) {
            const Bits = @Int(.unsigned, @bitSizeOf(T));
            for (src, 0..) |*value, i| value.* = switch (pattern_index) {
                0 => @bitCast(@as(Bits, @truncate((@as(u64, @intCast(i)) *% 0x9e3779b97f4a7c15) ^ 0xd1b54a32d192ed03))),
                1 => if (i % 2 == 0) std.math.minInt(T) else std.math.maxInt(T),
                else => std.math.maxInt(T),
            };
            return;
        }
        const high: T = @intCast(@min(std.math.maxInt(T), std.math.maxInt(Acc)));
        if (@typeInfo(Acc).int.signedness == .signed and @typeInfo(T).int.signedness == .signed) {
            const low: T = @intCast(@max(std.math.minInt(T), std.math.minInt(Acc)));
            for (src, 0..) |*value, i| value.* = switch (pattern_index) {
                0 => 0,
                1 => if (i % 2 == 0) high else -high,
                // Saturate both signs within a leaf; checked inputs instead
                // cancel in each pair, so every tree intermediate fits.
                else => if (overflow == .saturating)
                    (if (i % 4 < 2) high else low)
                else if (i % 2 == 0) high else -high,
            };
            return;
        }
        for (src, 0..) |*value, i| value.* = switch (pattern_index) {
            0 => 0,
            // At most 111 ones through max_length: even u8 stays unsaturated.
            1 => @intFromBool(i % 37 == 0),
            // Every cast is valid; u8->u64 intentionally never saturates.
            else => high,
        };
        return;
    }
    const Bits = @Int(.unsigned, @bitSizeOf(T));
    const tiny: T = @bitCast(@as(Bits, 1));
    const huge: T = if (T == f32) 0x1p24 else 0x1p53;
    for (src, 0..) |*value, i| {
        value.* = switch (pattern_index) {
            0 => blk: {
                // Reassociation or sequential accumulation changes these bits.
                const pattern = [_]T{ huge, 1, -huge, 3, -0.5, huge, -2, -huge, 0.25, 7, -3 };
                break :blk pattern[i % pattern.len];
            },
            1 => blk: {
                const pattern = [_]T{ tiny, tiny, -tiny, 0.0, -0.0, tiny, -tiny };
                break :blk pattern[i % pattern.len];
            },
            // Padding an odd tail with positive zero must not erase -0.
            2 => -0.0,
            else => @as(T, @floatFromInt(1 + (i * 73 + i / 7) % 251)) / 16,
        };
    }
}

fn checkLength(comptime T: type, comptime Acc: type, live: []T, len: usize, comptime overflow: z.Overflow) !void {
    const Bits = @Int(.unsigned, @bitSizeOf(Acc));
    const pattern_count = if (@typeInfo(Acc) == .int) 3 else 4;
    const placements: []const usize = if (len < 130)
        &.{ 0, 1, 2, 3, 4, 5, 6, 7, 8 }
    else
        &.{ 0, 1, 8 };

    for (0..pattern_count) |pattern| {
        fill(T, Acc, live[0..len], pattern, overflow);
        const expected: Bits = @bitCast(referenceTree(T, Acc, live[0..len], overflow));
        const exp_ord: Bits = if (@typeInfo(Acc) == .int) @bitCast(referenceOrdered(T, Acc, live[0..len], overflow)) else 0;
        for (placements) |placement| {
            const offset = if (placement < 8) placement else live.len - len;
            const src = live[offset..][0..len];
            try std.testing.expectEqual(@as(usize, 0), @intFromPtr(src.ptr) % @alignOf(T));
            if (placement == 1) {
                try std.testing.expect(@intFromPtr(src.ptr) % (4 * @sizeOf(T)) != 0);
                try std.testing.expect(@intFromPtr(src.ptr) % (8 * @sizeOf(T)) != 0);
            }
            fill(T, Acc, src, pattern, overflow);
            std.mem.doNotOptimizeAway(src.ptr);
            const actual: Bits = @bitCast(if (@typeInfo(Acc) == .int)
                z.sumTreeAs(T, Acc, src, overflow)
            else
                z.sumTree(T, src));
            if (expected != actual) std.debug.print("protected sumTree {s}->{s} length={d} address=0x{x} expected=0x{x} actual=0x{x}\n", .{
                @typeName(T), @typeName(Acc), src.len, @intFromPtr(src.ptr), expected, actual,
            });
            try std.testing.expectEqual(expected, actual);
            if (@typeInfo(Acc) == .int) {
                const ordered: Bits = @bitCast(z.sumOrderedAs(T, Acc, src, overflow));
                try std.testing.expectEqual(exp_ord, ordered);
            }
        }
    }
}

fn checkProtectedTree(comptime T: type, comptime Acc: type, comptime overflow: z.Overflow) !void {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const live_bytes = std.mem.alignForward(usize, (max_length + 7) * @sizeOf(T), page);
    // Match the existing protected-page fixture: reserve inaccessible memory,
    // then enable only the middle region. It may span several complete pages.
    const mapping = try std.posix.mmap(null, live_bytes + 2 * page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const middle = mapping[page..][0..live_bytes];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(middle.ptr)), live_bytes, .{ .READ = true, .WRITE = true }));
    const live: []T = @ptrCast(@alignCast(middle));

    // Empty input must not access even its first address, which is inaccessible.
    const unreadable: []const T = @ptrCast(@alignCast(mapping[0..0]));
    try expectTree(T, Acc, unreadable, overflow);
    const short_end: usize = if (@typeInfo(Acc) == .float) 516 else if (overflow == .wrapping or overflow == .saturating) 261 else 130;
    for (0..short_end) |len| try checkLength(T, Acc, live, len, overflow);
    var power: usize = if (@typeInfo(Acc) == .float) 1024 else 256;
    while (power < max_length) : (power *= 2) {
        for ([_]usize{ power - 1, power, power + 1 }) |len| try checkLength(T, Acc, live, len, overflow);
    }
}

test "sumTree f32 exact rounds need only element alignment and no page-edge padding" {
    try checkProtectedTree(f32, f32, .saturating);
}

test "sumTree f64 exact rounds need only element alignment and no page-edge padding" {
    try checkProtectedTree(f64, f64, .saturating);
}

test "sumTreeAs unsigned saturation needs only element alignment and no page-edge padding" {
    inline for (.{
        .{ u8, u8 },   .{ u8, u16 },  .{ u8, u32 },  .{ u8, u64 },
        .{ u16, u16 }, .{ u16, u32 }, .{ u16, u64 }, .{ u32, u32 },
        .{ u32, u64 }, .{ u64, u64 }, .{ i16, u8 },  .{ u16, u8 },
    }) |types| {
        try checkProtectedTree(types[0], types[1], .saturating);
    }
}

test "sumTreeAs signed fixed leaves need only element alignment and no page-edge padding" {
    inline for (.{
        .{ i8, i8 },   .{ i16, i16 }, .{ i32, i32 }, .{ i64, i64 }, .{ i16, i8 },
        .{ i8, i16 },  .{ i8, i32 },  .{ i8, i64 },  .{ u8, i16 },  .{ u8, i32 },
        .{ u8, i64 },  .{ i16, i32 }, .{ i16, i64 }, .{ u16, i32 }, .{ u16, i64 },
        .{ i32, i64 }, .{ u32, i64 },
    }) |types| {
        try checkProtectedTree(types[0], types[1], .saturating);
    }
    inline for (.{
        .{ i8, i8 },  .{ i16, i16 }, .{ i32, i32 }, .{ i64, i64 }, .{ i16, i8 },
        .{ i8, i32 }, .{ i16, i32 }, .{ i32, i64 }, .{ u8, u32 },  .{ u16, u32 },
    }) |types| {
        try checkProtectedTree(types[0], types[1], .checked);
    }
}

test "wrapping sums need only element alignment and no page-edge padding" {
    inline for (.{ i8, u8, i16, u16, i32, u32, i64, u64 }) |T| {
        try checkProtectedTree(T, T, .wrapping);
    }
}
