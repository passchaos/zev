const std = @import("std");
const s = @import("shared.zig");
extern fn old_ordinary([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) callconv(.c) usize;
extern fn old_fixed8([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) callconv(.c) usize;
extern fn next_ordinary([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) callconv(.c) usize;
extern fn next_fixed8([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) callconv(.c) usize;
const entries = [_]s.Entry{ old_ordinary, old_fixed8, next_ordinary, next_fixed8 } ++ s.entries;
const names = [_][]const u8{ "old_ordinary", "old_fixed8", "next_ordinary", "next_fixed8" } ++ s.names;

fn now(io: std.Io) i96 {
    return std.Io.Clock.now(.awake, io).nanoseconds;
}
fn number(args: anytype, default: usize) !usize {
    return if (args.next()) |arg| try std.fmt.parseUnsigned(usize, arg, 10) else default;
}
fn check(expected: []const f32, actual: []const f32) !void {
    if (!std.mem.eql(u8, std.mem.sliceAsBytes(expected), std.mem.sliceAsBytes(actual))) return error.IncorrectOutput;
}
fn batch(entry: s.Entry, words: []const u16, tokens: []const u32, width: usize, out: []f32, iterations: usize) usize {
    var result: usize = 0;
    for (0..iterations) |_| {
        result +%= entry(words.ptr, words.len, tokens.ptr, tokens.len, width, out.ptr, out.len);
        std.mem.doNotOptimizeAway(out.ptr);
    }
    return result;
}

pub fn main(init: std.process.Init) !void {
    var args = try init.minimal.args.iterateAllocator(init.gpa);
    defer args.deinit();
    _ = args.skip();
    var trace_args = args;
    if (trace_args.next()) |mode| if (std.mem.eql(u8, mode, "trace")) {
        const path = trace_args.next() orelse return error.MissingBank;
        const trace_rounds = try number(&trace_args, 20);
        const trace_duration = try number(&trace_args, 1_000_000);
        if (trace_args.next() != null) return error.InvalidArguments;
        return @import("trace.zig").run(init, path, trace_rounds, trace_duration, &entries, &names);
    };
    const width = try number(&args, 768);
    const n = try number(&args, 32);
    const rows = try number(&args, 1024);
    const rounds = try number(&args, 20);
    const duration = try number(&args, 1_000_000);
    const offset = try number(&args, 1);
    if (args.next() != null or rows == 0 or rows > 1 << 20 or width > 1 << 20 or n > 1 << 20 or width > (1 << 27) / rows or rounds == 0 or rounds > 1000 or duration == 0 or duration > 1_000_000_000 or offset > 31) return error.InvalidArguments;
    s.prepare();
    const storage = try init.gpa.alloc(u16, width * rows + offset + 32);
    defer init.gpa.free(storage);
    for (storage, 0..) |*word, i| word.* = 0x3c00 + @as(u16, @intCast(i *% 73 % 1280));
    const words = storage[offset..][0 .. width * rows];
    const tokens = try init.gpa.alloc(u32, n);
    defer init.gpa.free(tokens);
    for (tokens, 0..) |*id, i| id.* = @intCast((i * 257 + 11) % rows);
    const out = try init.gpa.alloc(f32, width + 2);
    defer init.gpa.free(out);
    const expected = try init.gpa.alloc(f32, width);
    defer init.gpa.free(expected);
    @memset(out, 7);
    @memset(expected, 7);
    const returned = s.reference(words, tokens, width, expected);
    for (entries, names) |entry, name| {
        if (batch(entry, words, tokens, width, out[1..][0..width], 4) != returned * 4) return error.IncorrectReturn;
        check(expected, out[1..][0..width]) catch |err| {
            std.debug.print("failed validation: {s}\n", .{name});
            return err;
        };
    }
    const probe_iterations = @max(1, @min(1000, (1 << 20) / @max(1, width * n)));
    var fastest: i96 = std.math.maxInt(i96);
    for (entries) |entry| {
        const begin = now(init.io);
        std.mem.doNotOptimizeAway(batch(entry, words, tokens, width, out[1..][0..width], probe_iterations));
        fastest = @min(fastest, @max(1, now(init.io) - begin));
    }
    const iterations: usize = @intCast(@max(1, @min(1_000_000, @divTrunc(@as(i96, @intCast(duration)) * probe_iterations, fastest))));
    var buffer: [8192]u8 = undefined;
    var writer = std.Io.File.Writer.init(.stdout(), init.io, &buffer);
    for (0..rounds) |round| {
        for (0..entries.len) |position| {
            const index = (round + if (round % 2 == 0) position else entries.len - 1 - position) % entries.len;
            const start = now(init.io);
            const result = batch(entries[index], words, tokens, width, out[1..][0..width], iterations);
            const elapsed = now(init.io) - start;
            if (result != returned * iterations or out[0] != 7 or out[width + 1] != 7) return error.IncorrectResult;
            try check(expected, out[1..][0..width]);
            try std.json.Stringify.value(.{ .width = width, .tokens = n, .rows = rows, .offset = offset, .round = round, .mode = names[index], .iterations = iterations, .elapsed_ns = elapsed, .verified = true }, .{}, &writer.interface);
            try writer.interface.writeByte('\n');
        }
    }
    try writer.interface.flush();
}
