const std = @import("std");

fn countStarts(bytes: []const u8) usize {
    const n = std.simd.suggestVectorLength(u8) orelse 1;
    const V = @Vector(n, u8);
    const mask: V = @splat(0xc0);
    const cont: V = @splat(0x80);
    var count: usize = 0;
    var i: usize = 0;
    while (bytes.len - i >= n) : (i += n) {
        const x: V = bytes[i..][0..n].*;
        count += std.simd.countTrues((x & mask) != cont);
    }
    for (bytes[i..]) |x| count += @intFromBool((x & 0xc0) != 0x80);
    return count;
}

fn entry(ptr: [*]const u8, len: usize) callconv(.c) usize {
    return countStarts(ptr[0..len]);
}

comptime {
    @export(&entry, .{ .name = @import("config").symbol });
}
