const std = @import("std");
const text = @import("text");
pub fn main(init: std.process.Init) !void {
    const plan = try text.resolve(init.io, .{ .pick = .available });
    const bytes: [129]u8 = @splat(1);
    if (plan.ieee(0, "123456789") != 0xcbf43926 or plan.castagnoli(0, "123456789") != 0xe3069283) return error.BadCrc;
    std.debug.print("ieee={x} castagnoli={x} Plan={d} mode={s} id={s}\n", .{ plan.ieee(0, &bytes), plan.castagnoli(0, &bytes), @sizeOf(text.Plan), @tagName(text.Manifest.mode), text.build_id });
}
