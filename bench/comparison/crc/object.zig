const std = @import("std");
const crc = @import("crc");
pub const panic = std.debug.simple_panic;
// A single-version auto Plan has no function pointer to extract. These host
// benchmark entries preserve the baseline body behind an explicit C boundary.
export fn zev_crc_base_ieee(previous: u32, bytes: [*]const u8, len: usize) u32 {
    return crc.ieee(previous, bytes[0..len]);
}
export fn zev_crc_base_castagnoli(previous: u32, bytes: [*]const u8, len: usize) u32 {
    return crc.castagnoli(previous, bytes[0..len]);
}
