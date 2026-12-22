pub fn valueTag(value: u64) u64 {
    return value ^ 0x123456789abcdef0;
}

pub fn lengthTag(bytes: []const u8) usize {
    return bytes.len ^ 0xa55a;
}
