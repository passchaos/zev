const std = @import("std");
const zev = @import("zev");
const release_options = @import("release_options");

pub fn main(init: std.process.Init) !void {
    const expected_tag = comptime "v" ++ release_options.version;
    if (!std.mem.eql(u8, zev.version, release_options.version)) return error.ReleaseVersionMismatch;

    var args = try init.minimal.args.iterateAllocator(init.gpa);
    defer args.deinit();
    _ = args.skip();
    const actual_tag = args.next() orelse expected_tag;
    if (!std.mem.eql(u8, actual_tag, expected_tag)) return error.ReleaseTagMismatch;

    var stdout_buffer: [256]u8 = undefined;
    var stdout_file_writer: std.Io.File.Writer = .init(.stdout(), init.io, &stdout_buffer);
    const stdout = &stdout_file_writer.interface;
    try stdout.print("release tag OK: {s} (version {s})\n", .{ expected_tag, zev.version });
    try stdout.flush();
}
