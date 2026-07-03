const std = @import("std");
const Io = std.Io;

const zev = @import("zev");

pub fn main(init: std.process.Init) !void {
    const io = init.io;

    var stdout_buffer: [1024]u8 = undefined;
    var stdout_file_writer: Io.File.Writer = .init(.stdout(), io, &stdout_buffer);
    const stdout = &stdout_file_writer.interface;

    const V = zev.Fixed(f32, 128);
    const input = [_]f32{ 1, 2, 3, 4 };
    const y = V.load(&input).mulAdd(V.splat(2), V.splat(1));

    try stdout.print("zev {s} on {s}\n", .{ zev.version, zev.targetSummary() });
    try stdout.print("Fixed(f32, 128): lanes={}, result={any}\n", .{ V.lane_count, y.toArray() });
    try stdout.flush();
}

test "demo vector" {
    const V = zev.Fixed(u8, 128);
    const v = V.iota(0, 1).addScalar(1);
    try std.testing.expectEqual(@as(u8, 1), v.lane(0));
    try std.testing.expectEqual(@as(u8, 16), v.lane(15));
}
