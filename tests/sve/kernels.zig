const z = @import("zev");

fn starts(comptime D: type, value: D.V) D.Mask {
    return D.ne(value & D.splat(0xc0), D.splat(0x80));
}

pub fn countStarts(bytes: []const u8) usize {
    return z.countIf(u8, bytes, starts);
}

pub fn countStartsSve(bytes: []const u8) usize {
    return z.intrinsics.sve.countStarts(bytes);
}
