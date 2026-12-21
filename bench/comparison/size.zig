const std = @import("std");
const text = @import("text");

pub fn main(init: std.process.Init) !void {
    const plan = try text.resolve(init.io, .{ .pick = .available });
    std.debug.print("count={d} Plan={d} bytes mode={s} id={s}\n", .{ plan.countStarts("Zig 和 SIMD"), @sizeOf(text.Plan), @tagName(text.Manifest.mode), text.build_id });
}
