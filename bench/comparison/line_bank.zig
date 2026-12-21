const std = @import("std");
pub const magic = "zev.lines/1" ++ "\x00" ** 5;

pub fn parse(allocator: std.mem.Allocator, data: []const u8) ![][]const u8 {
    if (data.len < 24 or !std.mem.eql(u8, data[0..16], magic)) return error.InvalidLineBank;
    const count = std.mem.readInt(u64, data[16..24], .little);
    if (count == 0 or count > 1_000_000 or count > (data.len - 24) / 8) return error.InvalidLineBank;
    const lines = try allocator.alloc([]const u8, @intCast(count));
    errdefer allocator.free(lines);
    var position: usize = 24;
    for (lines) |*line| {
        if (data.len - position < 8) return error.InvalidLineBank;
        const len = std.mem.readInt(u64, data[position..][0..8], .little);
        position += 8;
        if (len > data.len - position) return error.InvalidLineBank;
        line.* = data[position..][0..@intCast(len)];
        position += @intCast(len);
    }
    if (position != data.len) return error.InvalidLineBank;
    return lines;
}

test "line bank preserves empty and UTF8 lines and rejects truncation" {
    const data = magic ++ "\x02\x00\x00\x00\x00\x00\x00\x00" ++ "\x00" ** 8 ++ "\x03\x00\x00\x00\x00\x00\x00\x00" ++ "和";
    const lines = try parse(std.testing.allocator, data);
    defer std.testing.allocator.free(lines);
    try std.testing.expectEqual(@as(usize, 2), lines.len);
    try std.testing.expectEqualStrings("", lines[0]);
    try std.testing.expectEqualStrings("和", lines[1]);
    for ([_][]const u8{ data[0..23], data[0 .. data.len - 1], data ++ "x" }) |bad|
        try std.testing.expectError(error.InvalidLineBank, parse(std.testing.allocator, bad));
}
