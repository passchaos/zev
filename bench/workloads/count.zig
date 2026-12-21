//! ICUZ countCodepoints contract: count starts, without validating UTF-8.
const z = @import("zev");

pub fn countStarts(bytes: []const u8) usize {
    return z.countIf(u8, bytes, starts);
}

fn starts(comptime D: type, value: D.V) D.Mask {
    return D.ne(value & D.splat(0xc0), D.splat(0x80));
}

pub fn scalar(bytes: []const u8) usize {
    var count: usize = 0;
    for (bytes) |byte| count += @intFromBool(byte & 0xc0 != 0x80);
    return count;
}

/// The fixed-width implementation used by ICUZ, for a separate comparison.
pub fn fixed32(bytes: []const u8) usize {
    var count: usize = 0;
    var offset: usize = 0;
    while (bytes.len - offset >= 32) : (offset += 32) {
        const values: @Vector(32, u8) = bytes[offset..][0..32].*;
        const continuation = (values & @as(@Vector(32, u8), @splat(0xc0))) == @as(@Vector(32, u8), @splat(0x80));
        count += 32 - @popCount(@as(u32, @bitCast(continuation)));
    }
    return count + scalar(bytes[offset..]);
}
