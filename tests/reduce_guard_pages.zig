const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

const max_length = 4097;

// Deliberately use round-by-round scratch reduction, not the implementation's
// recursive power-of-two split or its fixed-width leaves.
fn referenceTree(comptime T: type, comptime Acc: type, src: []const T) Acc {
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
            scratch[2 * i] +| scratch[2 * i + 1]
        else
            scratch[2 * i] + scratch[2 * i + 1];
        if (len % 2 != 0) scratch[pairs] = scratch[len - 1];
        len = pairs + len % 2;
    }
    return scratch[0];
}

fn expectTree(comptime T: type, comptime Acc: type, src: []const T) !void {
    const Bits = @Int(.unsigned, @bitSizeOf(Acc));
    const expected: Bits = @bitCast(referenceTree(T, Acc, src));
    std.mem.doNotOptimizeAway(src.ptr);
    const actual: Bits = @bitCast(if (@typeInfo(Acc) == .int)
        z.sumTreeAs(T, Acc, src, .saturating)
    else
        z.sumTree(T, src));
    if (expected != actual) std.debug.print("protected sumTree {s}->{s} length={d} address=0x{x} expected=0x{x} actual=0x{x}\n", .{
        @typeName(T), @typeName(Acc), src.len, @intFromPtr(src.ptr), expected, actual,
    });
    try std.testing.expectEqual(expected, actual);
}

fn fill(comptime T: type, comptime Acc: type, src: []T, pattern_index: usize) void {
    if (@typeInfo(Acc) == .int) {
        const high: T = @intCast(@min(std.math.maxInt(T), std.math.maxInt(Acc)));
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

fn checkLength(comptime T: type, comptime Acc: type, live: []T, len: usize) !void {
    // Offset zero abuts the leading guard. Offsets 1..7 retain only element
    // alignment and exercise every start residue for fixed 4/8-element leaves.
    // The final placement abuts the trailing guard: there is NO tail padding.
    // Short lengths sweep every alignment at that exact trailing boundary too.
    for (0..9) |placement| {
        const offset = if (placement < 8) placement else live.len - len;
        const src = live[offset..][0..len];
        try std.testing.expectEqual(@as(usize, 0), @intFromPtr(src.ptr) % @alignOf(T));
        if (placement == 1) {
            try std.testing.expect(@intFromPtr(src.ptr) % (4 * @sizeOf(T)) != 0);
            try std.testing.expect(@intFromPtr(src.ptr) % (8 * @sizeOf(T)) != 0);
        }
        const pattern_count = if (@typeInfo(Acc) == .int) 3 else 4;
        for (0..pattern_count) |pattern| {
            fill(T, Acc, src, pattern);
            try expectTree(T, Acc, src);
        }
    }
}

fn checkProtectedTree(comptime T: type, comptime Acc: type) !void {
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
    try expectTree(T, Acc, unreadable);
    for (0..130) |len| try checkLength(T, Acc, live, len);
    var power: usize = 256;
    while (power < max_length) : (power *= 2) {
        for ([_]usize{ power - 1, power, power + 1 }) |len| try checkLength(T, Acc, live, len);
    }
}

test "sumTree f32 exact rounds need only element alignment and no page-edge padding" {
    try checkProtectedTree(f32, f32);
}

test "sumTree f64 exact rounds need only element alignment and no page-edge padding" {
    try checkProtectedTree(f64, f64);
}

test "sumTreeAs unsigned saturation needs only element alignment and no page-edge padding" {
    inline for (.{ .{ u8, u8 }, .{ u64, u64 }, .{ i16, u8 }, .{ u8, u64 } }) |types| {
        try checkProtectedTree(types[0], types[1]);
    }
}
