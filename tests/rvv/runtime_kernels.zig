const z = @import("zev");

pub fn countStarts(bytes: []const u8) usize {
    var count: usize = 0;
    for (bytes) |byte| count += @intFromBool(byte < 128 or byte >= 192);
    return count;
}
pub fn countStartsRvv(bytes: []const u8) usize {
    return z.intrinsics.rvv.countStarts(bytes);
}
pub fn vectorBytes() usize {
    return 0;
}
pub fn vectorBytesRvv() usize {
    return z.intrinsics.rvv.vectorBytes();
}
