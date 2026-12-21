const std = @import("std");
const Entry = *const fn ([*]const u8, usize) callconv(.c) usize;
const base = @extern(Entry, .{ .name = "proof_base" });
const alt = @extern(Entry, .{ .name = "proof_alt" });

pub fn main() !void {
    var input: [192]u8 = undefined;
    for (&input, 0..) |*p, i| p.* = @truncate(i * 37);
    for (0..64) |offset| {
        for (0..130) |len| {
            const s = input[offset..][0..len];
            var expected: usize = 0;
            for (s) |x| expected += @intFromBool(x < 128 or x >= 192);
            if (base(s.ptr, len) != expected) return error.BadBase;
            if (alt(s.ptr, len) != expected) return error.BadAlt;
        }
    }
    std.debug.print("8320 inputs matched both objects\n", .{});
}
