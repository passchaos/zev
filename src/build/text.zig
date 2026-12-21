const std = @import("std");
pub const Text = struct {
    b: *std.Build,
    bytes: std.ArrayList(u8) = .empty,
    pub fn add(self: *@This(), value: []const u8) void {
        self.bytes.appendSlice(self.b.allocator, value) catch @panic("OOM");
    }
    pub fn print(self: *@This(), comptime fmt: []const u8, args: anytype) void {
        self.add(self.b.fmt(fmt, args));
    }
    pub fn slice(self: *@This()) []const u8 {
        return self.bytes.items;
    }
};
pub fn quoted(b: *std.Build, value: []const u8) []const u8 {
    var out: Text = .{ .b = b };
    out.add("\"");
    for (value) |byte| switch (byte) {
        '"' => out.add("\\\""),
        '\\' => out.add("\\\\"),
        '\n' => out.add("\\n"),
        '\r' => out.add("\\r"),
        '\t' => out.add("\\t"),
        0...8, 11...12, 14...31, 127 => out.print("\\x{x:0>2}", .{byte}),
        else => out.bytes.append(b.allocator, byte) catch @panic("OOM"),
    };
    out.add("\"");
    return out.slice();
}
pub fn identifier(b: *std.Build, value: []const u8) []const u8 {
    return b.fmt("@{s}", .{quoted(b, value)});
}
