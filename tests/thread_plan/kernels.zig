const z = @import("zev");

pub fn countStarts(bytes: []const u8) usize {
    var count: usize = 0;
    for (bytes) |byte| count += @intFromBool(byte < 128 or byte >= 192);
    return count;
}

fn starts(comptime D: type, value: D.V) D.Mask {
    return D.ne(value & D.splat(0xc0), D.splat(0x80));
}

pub fn countSpecial(bytes: []const u8) usize {
    return z.countIf(u8, bytes, starts);
}
