//! Replay existing frozen Hetu banks without changing token IDs or row spacing.
const std = @import("std");
const s = @import("shared.zig");
const Call = struct { tokens: []const u32, expected: []const f32 };

fn take(comptime T: type, data: []const u8, cursor: *usize) !T {
    if (data.len - cursor.* < @sizeOf(T)) return error.TruncatedBank;
    const result = std.mem.readInt(T, data[cursor.*..][0..@sizeOf(T)], .little);
    cursor.* += @sizeOf(T);
    return result;
}
fn check(expected: []const f32, actual: []const f32) !void {
    if (!std.mem.eql(u8, std.mem.sliceAsBytes(expected), std.mem.sliceAsBytes(actual))) return error.IncorrectOutput;
}
fn now(io: std.Io) i96 {
    return std.Io.Clock.now(.awake, io).nanoseconds;
}
fn batch(entry: s.Entry, weights: []const u16, calls: []const Call, width: usize, out: []f32, iterations: usize) usize {
    var result: usize = 0;
    for (0..iterations) |_| {
        for (calls, 0..) |call, i| {
            result +%= entry(weights.ptr, weights.len, call.tokens.ptr, call.tokens.len, width, out[i * width ..].ptr, width);
            std.mem.doNotOptimizeAway(out.ptr);
        }
    }
    return result;
}

pub fn run(init: std.process.Init, path: []const u8, rounds: usize, duration: usize, entries: []const s.Entry, names: []const []const u8) !void {
    if (rounds == 0 or rounds > 1000 or duration == 0 or duration > 1_000_000_000) return error.InvalidArguments;
    var arena = std.heap.ArenaAllocator.init(init.gpa);
    defer arena.deinit();
    const gpa = arena.allocator();
    const data = try std.Io.Dir.cwd().readFileAlloc(init.io, path, gpa, .limited(4 << 20));
    if (data.len < 36 or !std.mem.eql(u8, data[0..16], "zev.lex-bank/1\x00\x00")) return error.InvalidBank;
    var cursor: usize = 16;
    const width: usize = try take(u32, data, &cursor);
    const vocab: usize = try take(u32, data, &cursor);
    const rows: usize = try take(u32, data, &cursor);
    const count: usize = try take(u32, data, &cursor);
    const offset: usize = try take(u32, data, &cursor);
    if (width != 4096 or vocab != 248320 or rows == 0 or rows > 82 or count == 0 or count > 21 or offset != 4680) return error.InvalidBank;
    // The allocation is sparse: only the original fetched rows are initialized.
    // All call IDs are checked against 'present' before the timing starts.
    const storage = try gpa.alloc(u16, width * vocab + offset / 2);
    const weights = storage[offset / 2 ..];
    const present = try gpa.alloc(bool, vocab);
    @memset(present, false);
    for (0..rows) |_| {
        const id: usize = try take(u32, data, &cursor);
        if (id >= vocab or present[id]) return error.InvalidBank;
        present[id] = true;
        for (weights[id * width ..][0..width]) |*word| word.* = try take(u16, data, &cursor);
    }
    var tokens_total: usize = 0;
    const calls = try gpa.alloc(Call, count);
    const expected = try gpa.alloc(f32, width * count);
    for (calls, 0..) |*call, i| {
        const n: usize = try take(u32, data, &cursor);
        if (n == 0 or n > 31) return error.InvalidBank;
        const ids = try gpa.alloc(u32, n);
        for (ids) |*id| {
            id.* = try take(u32, data, &cursor);
            if (id.* >= vocab or !present[id.*]) return error.InvalidBank;
        }
        const golden = expected[i * width ..][0..width];
        for (golden) |*value| value.* = @bitCast(@as(u32, try take(u16, data, &cursor)) << 16);
        call.* = .{ .tokens = ids, .expected = golden };
        tokens_total += n;
    }
    if (cursor != data.len) return error.InvalidBank;
    const output = try gpa.alloc(f32, width * count + 2);
    @memset(output, 7);
    const actual = output[1 .. output.len - 1];
    s.prepare();
    for (calls, 0..) |call, i| {
        if (s.reference(weights, call.tokens, width, actual[i * width ..][0..width]) != width) return error.IncorrectReturn;
    }
    try check(expected, actual);
    for (entries, names) |entry, name| {
        if (batch(entry, weights, calls, width, actual, 4) != width * count * 4) return error.IncorrectReturn;
        check(expected, actual) catch |err| {
            std.debug.print("frozen output mismatch: {s}\n", .{name});
            return err;
        };
    }
    var fastest: i96 = std.math.maxInt(i96);
    for (entries) |entry| {
        const start = now(init.io);
        std.mem.doNotOptimizeAway(batch(entry, weights, calls, width, actual, 1));
        fastest = @min(fastest, @max(1, now(init.io) - start));
    }
    const iterations: usize = @intCast(@max(1, @min(1_000_000, @divTrunc(@as(i96, @intCast(duration)), fastest))));
    var buffer: [8192]u8 = undefined;
    var writer = std.Io.File.Writer.init(.stdout(), init.io, &buffer);
    for (0..rounds) |round| {
        for (0..entries.len) |position| {
            const index = (round + if (round % 2 == 0) position else entries.len - 1 - position) % entries.len;
            const start = now(init.io);
            const result = batch(entries[index], weights, calls, width, actual, iterations);
            const elapsed = now(init.io) - start;
            if (result != width * count * iterations or output[0] != 7 or output[output.len - 1] != 7) return error.IncorrectReturn;
            try check(expected, actual);
            try std.json.Stringify.value(.{ .width = width, .tokens = tokens_total, .rows = vocab, .offset = offset, .calls = count, .fetched_rows = rows, .round = round, .mode = names[index], .iterations = iterations, .elapsed_ns = elapsed, .verified = true }, .{}, &writer.interface);
            try writer.interface.writeByte('\n');
        }
    }
    try writer.interface.flush();
}

test "frozen lexical integer reader rejects truncation without advancing" {
    var cursor: usize = 0;
    try std.testing.expectEqual(@as(u32, 0x04030201), try take(u32, &.{ 1, 2, 3, 4, 5 }, &cursor));
    try std.testing.expectEqual(@as(usize, 4), cursor);
    try std.testing.expectError(error.TruncatedBank, take(u16, &.{ 1, 2, 3, 4, 5 }, &cursor));
    try std.testing.expectEqual(@as(usize, 4), cursor);
    try std.testing.expectEqual(@as(u8, 5), try take(u8, &.{ 1, 2, 3, 4, 5 }, &cursor));
    try std.testing.expectError(error.TruncatedBank, take(u8, &.{ 1, 2, 3, 4, 5 }, &cursor));
}
