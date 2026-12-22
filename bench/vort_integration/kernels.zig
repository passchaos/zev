const crc = @import("crc");

pub fn ieee(previous: u32, bytes: []const u8) u32 {
    return crc.ieeePmull(previous, bytes);
}

pub fn castagnoli(previous: u32, bytes: []const u8) u32 {
    return crc.castagnoliPmull(previous, bytes);
}
