//! Developer-only independent execution of the exact Hetu implementation.
const std = @import("std");
const hetu = @import("hetu_lexical");
const bank = @import("lexical_bank.zig");

pub fn main(init: std.process.Init) !void {
    var args = try init.minimal.args.iterateAllocator(init.gpa);
    defer args.deinit();
    _ = args.skip();
    const file = args.next() orelse return error.MissingBank;
    if (args.next() != null) return error.InvalidArguments;
    const data = try std.Io.Dir.cwd().readFileAlloc(init.io, file, init.gpa, .limited(4 << 20));
    defer init.gpa.free(data);
    var parsed = try bank.parse(init.gpa, data);
    defer parsed.deinit();
    var checkpoint = try hetu.safetensors.View.parse(init.gpa, parsed.checkpoint);
    defer checkpoint.deinit();
    for (parsed.options) |option| {
        var prepared: hetu.preparation.PreparedRecord = undefined;
        prepared.input_ids = option.tokens[0..option.count];
        prepared.option_spans = &.{.{ .start = 0, .end = option.count }};
        const output = option.output[0..parsed.width];
        try hetu.lexical.means(&checkpoint, prepared, parsed.width, output);
        for (output, option.expected[0..parsed.width]) |actual, expected| {
            if (@as(u32, @bitCast(actual)) != @as(u32, @bitCast(expected))) return error.HetuOracleMismatch;
        }
        if ((option.output - 1)[0] != 7 or option.output[parsed.width] != 7) return error.SentinelOverwritten;
    }
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
    std.debug.print("hetu lexical verified: {d} options x {d} columns; bank sha256={s}\n", .{ parsed.options.len, parsed.width, &std.fmt.bytesToHex(digest, .lower) });
}
