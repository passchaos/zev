const std = @import("std");
const one = @import("one");
const experiment = @import("experiment");
const fixture = @import("fixture");

pub fn main(init: std.process.Init) !void {
    const input = try fixture.make(init.gpa, 65536, true);
    defer input.deinit(init.gpa);
    const output = try init.gpa.alloc(u8, input.expected.len);
    defer init.gpa.free(output);
    const single = try one.resolve(init.io, .{ .pick = .available });
    const available = try experiment.resolve(init.io, .{ .pick = .available });
    if (single.huffman(input.weights, input.streams, &input.lengths, output) != output.len) return error.BadSingle;
    if (!std.mem.eql(u8, input.expected, output)) return error.BadSingleOutput;
    if (available.huffman(input.weights, input.streams, &input.lengths, output) != output.len) return error.BadExperiment;
    if (!std.mem.eql(u8, input.expected, output)) return error.BadExperimentOutput;
    std.debug.print("huffman bytes={d} single={s} Plan={d} experiment={s} selected={s} id={s} experiment_id={s}\n", .{
        output.len,                                                        @tagName(one.Manifest.mode), @sizeOf(one.Plan),   @tagName(experiment.Manifest.mode),
        @tagName(available.explain(.huffman, input.streams.len).selected), one.build_id,                experiment.build_id,
    });
}
