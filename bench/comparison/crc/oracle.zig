fn compute(comptime polynomial: u32, previous: u32, bytes: []const u8) u32 {
    var state = ~previous;
    for (bytes) |byte| {
        state ^= byte;
        for (0..8) |_| state = (state >> 1) ^ (polynomial & (0 -% (state & 1)));
    }
    return ~state;
}
pub fn ieee(previous: u32, bytes: []const u8) u32 {
    return compute(0xedb88320, previous, bytes);
}
pub fn castagnoli(previous: u32, bytes: []const u8) u32 {
    return compute(0x82f63b78, previous, bytes);
}
