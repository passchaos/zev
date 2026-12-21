const std = @import("std");
const z = @import("zev");

fn starts(comptime D: type, value: D.V) D.Mask {
    return D.ne(value & D.splat(0xc0), D.splat(0x80));
}

pub fn main() void {
    const text = "Zig 和 SIMD";
    std.debug.print("zev {s}: {d} codepoint starts\n", .{ z.version, z.countIf(u8, text, starts) });
}

test "demo counts UTF-8 starts" {
    try std.testing.expectEqual(@as(usize, 10), z.countIf(u8, "Zig 和 SIMD", starts));
}
