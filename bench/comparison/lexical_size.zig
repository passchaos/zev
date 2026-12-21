const std = @import("std");
const text = @import("text");

pub fn main(init: std.process.Init) !void {
    const plan = try text.resolve(init.io, .{ .pick = .available });
    var output: [9]f32 = undefined;
    const words: [27]u16 = @splat(0x3f80);
    std.mem.doNotOptimizeAway(&words);
    if (plan.lexicalMeans(&words, &.{ 0, 1, 2 }, 9, &output) != 9) return error.BadLength;
    for (output) |value| if (@as(u32, @bitCast(value)) != 0x3f800000) return error.BadBf16;
    std.debug.print("lexical=9 Plan={d} bytes mode={s} selected={s} id={s}\n", .{ @sizeOf(text.Plan), @tagName(text.Manifest.mode), @tagName(plan.explain(.lexicalMeans, 0).selected), text.build_id });
}
