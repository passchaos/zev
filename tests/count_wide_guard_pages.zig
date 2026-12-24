const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

const WideTypes = .{ u16, i16, u32, i32, f32, u64, i64, f64 };

fn countNonzeroGreaterThan90(comptime D: type, value: D.V) D.Mask {
    if (D.eq(value, D.splat(0)).any()) @panic("countIf predicate received a zero element");
    return D.gt(value, D.splat(90));
}

fn expectCountIfWide(comptime T: type, src: []const T) !void {
    var expected: usize = 0;
    for (src) |value| {
        if (value > @as(T, 90)) expected += 1;
    }
    std.mem.doNotOptimizeAway(src.ptr);
    try std.testing.expectEqual(expected, z.countIf(T, src, countNonzeroGreaterThan90));
}

fn fillPattern(comptime T: type, dst: []T) void {
    const vals = [_]i32{ 1, 90, 91, 127, 255, 29, 97 };
    for (dst, 0..) |*slot, i| {
        const v = vals[(i * 3 + i / 8) % vals.len];
        slot.* = switch (@typeInfo(T)) {
            .float => @floatFromInt(if (i % 9 == 0) -v else v),
            .int => |info| if (info.signedness == .signed)
                @intCast(if (i % 9 == 0) -v else v)
            else
                @intCast(v),
            else => unreachable,
        };
    }
}

test "wide countIf never reads past leading or trailing PROT_NONE guard pages across all 8 types" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const live_bytes = page * 3;
    const mapping = try std.posix.mmap(null, live_bytes + page * 2, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const middle = mapping[page..][0..live_bytes];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(middle.ptr)), live_bytes, .{ .READ = true, .WRITE = true }));

    inline for (WideTypes) |T| {
        const live: []T = @ptrCast(@alignCast(middle));
        const hit: T = 97;
        const miss: T = 17;

        // Empty slice whose pointer sits directly on a PROT_NONE page must perform zero reads.
        const empty_unreadable: []const T = @as([*]const T, @ptrCast(@alignCast(mapping.ptr)))[0..0];
        try std.testing.expectEqual(@as(usize, 0), z.countIf(T, empty_unreadable, countNonzeroGreaterThan90));

        // Exhaustive short & medium lengths pinned to both guard-page edges.
        for (0..138) |len| {
            for ([_][]T{ live[0..len], live[live.len - len ..] }) |src| {
                fillPattern(T, src);
                try expectCountIfWide(T, src);

                if (len > 66) continue;
                @memset(src, miss);
                try expectCountIfWide(T, src);
                for (src) |*slot| {
                    slot.* = hit;
                    try expectCountIfWide(T, src);
                    slot.* = miss;
                }
            }
        }

        // Alignment-prologue and multi-batch boundary lengths at both guard-page edges.
        const boundaries = [_]usize{ 192, 256, 384, 512, 768, 1024 };
        for (boundaries) |boundary| {
            if (boundary + 1 > live.len) continue;
            for ([_]usize{ boundary - 1, boundary, boundary + 1 }) |len| {
                for ([_][]T{ live[0..len], live[live.len - len ..] }) |src| {
                    @memset(src, hit);
                    try expectCountIfWide(T, src);
                    @memset(src, miss);
                    try expectCountIfWide(T, src);
                    fillPattern(T, src);
                    try expectCountIfWide(T, src);
                }
            }
        }
    }
}

test "wide countIf u16 and i16 preserve counts across >524160 flush boundary at PROT_NONE guard pages" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const max_elems: usize = 530_000;
    const live_bytes = std.mem.alignForward(usize, max_elems * @sizeOf(u16), page);
    const mapping = try std.posix.mmap(null, live_bytes + page * 2, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const middle = mapping[page..][0..live_bytes];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(middle.ptr)), live_bytes, .{ .READ = true, .WRITE = true }));

    const lengths = [_]usize{ 65_535, 65_536, 65_537, 524_159, 524_160, 524_161, 524_224, 524_225, max_elems };
    inline for (.{ u16, i16 }) |T| {
        const live: []T = @ptrCast(@alignCast(middle));
        const hit: T = 109;
        const miss: T = 61;
        for (lengths) |len| {
            for ([_][]T{ live[0..len], live[live.len - len ..] }) |src| {
                @memset(src, hit);
                std.mem.doNotOptimizeAway(src.ptr);
                try std.testing.expectEqual(len, z.countIf(T, src, countNonzeroGreaterThan90));

                @memset(src, miss);
                src[0] = hit;
                src[len - 1] = hit;
                std.mem.doNotOptimizeAway(src.ptr);
                try std.testing.expectEqual(@as(usize, 2), z.countIf(T, src, countNonzeroGreaterThan90));
            }
        }
    }
}
