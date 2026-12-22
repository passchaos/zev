const std = @import("std");
const hetu = @import("hetu_lexical");
const options = @import("integration_options");
const bank = @import("lexical_bank.zig");

test {
    _ = hetu.lexical;
}

const Request = struct {
    id: []const u8,
    input_ids: []const u32,
    option_spans: []const hetu.preparation.Span,
};

fn countObserved() usize {
    if (options.observe) return @import("zev_lexical").observed(.fixed8, .base);
    return 0;
}

noinline fn means(checkpoint: *const hetu.safetensors.View, request: Request, width: usize, output: []f32) !void {
    // The lexical stage only uses these fields of the prepared record.
    var prepared: hetu.preparation.PreparedRecord = undefined;
    prepared.input_ids = request.input_ids;
    prepared.option_spans = request.option_spans;
    std.mem.doNotOptimizeAway(request.input_ids.ptr);
    try hetu.lexical.means(checkpoint, prepared, width, output);
    std.mem.doNotOptimizeAway(output.ptr);
}

fn verify(output: []const f32, expected: []const bank.Option, width: usize) !void {
    for (expected, 0..) |option, i| {
        for (output[i * width ..][0..width], option.expected[0..width]) |actual, reference| {
            if (@as(u32, @bitCast(actual)) != @as(u32, @bitCast(reference))) return error.LexicalBitsDiffer;
        }
    }
}

test "Hetu lexical candidate accepts unaligned checkpoint data via the original path" {
    const header = "{\"lm_head.weight\":{\"dtype\":\"BF16\",\"shape\":[1,1],\"data_offsets\":[0,2]}}";
    const offset = (8 + header.len) | 1;
    var bytes: [offset + 2]u8 align(2) = undefined;
    std.mem.writeInt(u64, bytes[0..8], offset - 8, .little);
    @memset(bytes[8..offset], ' ');
    @memcpy(bytes[8..][0..header.len], header);
    std.mem.writeInt(u16, bytes[offset..][0..2], 0x3f80, .little);
    var checkpoint = try hetu.safetensors.View.parse(std.testing.allocator, &bytes);
    defer checkpoint.deinit();
    var output: [1]f32 = undefined;
    const before = countObserved();
    try means(&checkpoint, .{ .id = "unaligned", .input_ids = &.{0}, .option_spans = &.{.{ .start = 0, .end = 1 }} }, 1, &output);
    try std.testing.expectEqual(@as(f32, 1.0), output[0]);
    try std.testing.expectEqual(before, countObserved());
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);
    if (args.len != 4) return error.ExpectedBankRequestsIterations;
    const iterations = try std.fmt.parseInt(usize, args[3], 10);
    if (iterations == 0) return error.InvalidIterationCount;
    const dir = std.Io.Dir.cwd();
    const bytes = try dir.readFileAlloc(init.io, args[1], allocator, .limited(4 << 20));
    const records = try dir.readFileAlloc(init.io, args[2], allocator, .limited(4 << 20));
    const requests = try std.json.parseFromSlice([]Request, allocator, records, .{});
    var parsed = try bank.parse(allocator, bytes);
    defer parsed.deinit();
    var checkpoint = try hetu.safetensors.View.parse(allocator, parsed.checkpoint);
    defer checkpoint.deinit();
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    const writer = &stdout.interface;
    var offset: usize = 0;
    for (requests.value) |request| {
        const expected = parsed.options[offset..][0..request.option_spans.len];
        offset += expected.len;
        for (request.option_spans, expected) |span, option| {
            if (span.start >= span.end or span.end > request.input_ids.len or
                !std.mem.eql(u32, request.input_ids[span.start..span.end], option.tokens[0..option.count]))
                return error.RequestSpanDiffers;
        }
        const padded = try allocator.alignedAlloc(f32, .@"64", expected.len * parsed.width + 2);
        padded[0] = 7;
        padded[padded.len - 1] = 7;
        const output = padded[1 .. padded.len - 1];
        const before = countObserved();
        try means(&checkpoint, request, parsed.width, output);
        const calls = countObserved() - before;
        if (calls != if (options.observe) expected.len else 0) return error.WrongKernelCallCount;
        try verify(output, expected, parsed.width);

        const start = std.Io.Clock.awake.now(init.io);
        for (0..iterations) |_| try means(&checkpoint, request, parsed.width, output);
        const elapsed = start.durationTo(std.Io.Clock.awake.now(init.io)).nanoseconds;
        try verify(output, expected, parsed.width);
        if (padded[0] != 7 or padded[padded.len - 1] != 7) return error.SentinelOverwritten;
        try std.json.Stringify.value(.{
            .id = request.id,
            .iterations = iterations,
            .elapsed_ns = elapsed,
            .calls = calls,
            .options = expected.len,
            .checked_elements = output.len,
        }, .{}, writer);
        try writer.writeByte('\n');
    }
    if (offset != parsed.options.len) return error.MissingOptions;
    try writer.flush();
}
