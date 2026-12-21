pub const Case = struct { name: []const u8, weights: []const u8, streams: []const u8, frame: []const u8, input: []const u8, lengths: [4]u32, output_bytes: usize };
pub const cases = [_]Case{
    .{ .name = "design", .weights = @embedFile("design.weights.bin"), .streams = @embedFile("design.streams.bin"), .frame = @embedFile("design.frame.bin"), .input = @embedFile("design.input.bin"), .lengths = .{ 3894, 3805, 3872, 3917 }, .output_bytes = 18798 },
    .{ .name = "core", .weights = @embedFile("core.weights.bin"), .streams = @embedFile("core.streams.bin"), .frame = @embedFile("core.frame.bin"), .input = @embedFile("core.input.bin"), .lengths = .{ 551, 528, 549, 547 }, .output_bytes = 3260 },
    .{ .name = "ops", .weights = @embedFile("ops.weights.bin"), .streams = @embedFile("ops.streams.bin"), .frame = @embedFile("ops.frame.bin"), .input = @embedFile("ops.input.bin"), .lengths = .{ 343, 347, 350, 360 }, .output_bytes = 2137 },
    .{ .name = "decoder", .weights = @embedFile("decoder.weights.bin"), .streams = @embedFile("decoder.streams.bin"), .frame = @embedFile("decoder.frame.bin"), .input = @embedFile("decoder.input.bin"), .lengths = .{ 364, 361, 368, 372 }, .output_bytes = 2223 },
};
