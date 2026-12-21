const std = @import("std");
const shared = @import("calls.zig");

fn check(original: *const shared.Calls, kind: shared.Kind, previous: u32, bytes: []const u8) !void {
    var calls = original.*;
    calls.retarget(bytes.len);
    const expected = shared.Calls.scalar(kind, previous, bytes);
    for (shared.modes) |mode| {
        if (calls.batch(mode, kind, previous, bytes, 1) != expected) {
            std.debug.print("CRC mismatch kind={s} mode={s} len={d} previous={x}\n", .{ @tagName(kind), @tagName(mode), bytes.len, previous });
            return error.IncorrectComparison;
        }
        const split = bytes.len / 2;
        calls.retarget(split);
        const first: u32 = @intCast(calls.batch(mode, kind, previous, bytes[0..split], 1));
        calls.retarget(bytes.len - split);
        if (calls.batch(mode, kind, first, bytes[split..], 1) != expected) return error.IncorrectIncrementalComparison;
        calls.retarget(bytes.len);
    }
}

pub fn run(calls: *const shared.Calls) !usize {
    var input: [640]u8 = undefined;
    var count: usize = 0;
    for (0..2) |pattern| {
        for (&input, 0..) |*byte, i| byte.* = if (pattern == 0) @truncate(i * 73 + 11) else 0xff;
        for (0..16) |offset| for ([_]u32{ 0, 0xdeadbeef }) |previous| for ([_]shared.Kind{ .ieee, .castagnoli }) |kind| {
            for (0..130) |length| {
                try check(calls, kind, previous, input[offset..][0..length]);
                count += 1;
            }
            for ([_]usize{ 511, 512, 513 }) |length| {
                try check(calls, kind, previous, input[offset..][0..length]);
                count += 1;
            }
        };
    }
    if (shared.Calls.scalar(.ieee, 0, "123456789") != 0xcbf43926 or shared.Calls.scalar(.castagnoli, 0, "123456789") != 0xe3069283) return error.IncorrectOracle;
    return count;
}
