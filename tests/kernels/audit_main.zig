const std = @import("std");
const text = @import("text");
pub fn main(init: std.process.Init) !void {
    const ops = try text.resolve(init.io, .{ .pick = .available });
    const bytes: [513]u8 = @splat(1);
    if (ops.countStarts(&bytes) != bytes.len or ops.restrictedCount(&bytes) != bytes.len) return error.BadKernel;
    std.debug.print("build_id={s} selected={s}\n", .{text.build_id, @tagName(ops.explain(.countStarts, bytes.len).selected)});
}
