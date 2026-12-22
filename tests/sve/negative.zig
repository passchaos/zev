const z = @import("zev");

export fn count(bytes: [*]const u8, len: usize) usize {
    return z.intrinsics.sve.countStarts(bytes[0..len]);
}
