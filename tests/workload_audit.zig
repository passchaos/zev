const std = @import("std");
const workloads = @import("workloads");

pub fn main(init: std.process.Init) !void {
    const plan = try workloads.resolve(init.io, .{ .pick = .available });
    const bytes: [129]u8 = @splat(1);
    var output: [9]f32 = undefined;
    const weights: [27]u16 = @splat(0x3f80);
    std.debug.print("count={d} ieee={x} crc32c={x} lexical={d}/{d} id={s}\n", .{
        plan.countStarts(&bytes),                               plan.ieee(0, &bytes),                               plan.castagnoli(0, &bytes),
        plan.lexicalMeans(&weights, &.{ 0, 1, 2 }, 9, &output), plan.lexical8(&weights, &.{ 0, 1, 2 }, 9, &output), workloads.build_id,
    });
    inline for (.{ .countStarts, .ieee, .castagnoli, .lexicalMeans, .lexical8 }) |kernel| {
        const report = plan.explain(kernel, 129);
        std.debug.print("{s} selected={s} calls={d} source={s}\n", .{ @tagName(kernel), @tagName(report.selected), workloads.observed(kernel, report.selected), report.probe_source });
    }
}
