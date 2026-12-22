const std = @import("std");
const line_bank = @import("line_bank");
const kernels = @import("kernels.zig");
const cache_line_bytes = 64;

fn scalar(bytes: []const u8) usize {
    var count: usize = 0;
    for (bytes) |byte| count += @intFromBool(byte & 0xc0 != 0x80);
    return count;
}

noinline fn batch(run: kernels.Entry, lines: []const []const u8, repetitions: usize) usize {
    var total: usize = 0;
    for (0..repetitions) |_| {
        asm volatile ("" ::: .{ .memory = true });
        for (lines) |line| total +%= run(line.ptr, line.len);
    }
    return total;
}

fn emit(writer: *std.Io.Writer, record: anytype) !void {
    try std.json.Stringify.value(record, .{ .emit_null_optional_fields = false }, writer);
    try writer.writeByte('\n');
}

fn alignFirstLine(
    allocator: std.mem.Allocator,
    bank: []const u8,
    lines: [][]const u8,
    offset: u6,
) !void {
    const original_base = @intFromPtr(bank.ptr);
    const first_payload = @intFromPtr(lines[0].ptr) - original_base;
    const padding = (@as(usize, offset) + cache_line_bytes - first_payload % cache_line_bytes) % cache_line_bytes;
    const storage = try allocator.alignedAlloc(u8, .@"64", bank.len + padding);
    const copy = storage[padding..];
    @memcpy(copy, bank);
    for (lines) |*line| {
        const source = line.*;
        const start = @intFromPtr(source.ptr) - original_base;
        line.* = copy[start..][0..source.len];
    }
}

fn rowStride(length: usize) usize {
    // An empty row still gets its own address before the next row.
    return std.mem.alignForward(usize, @max(length, 1), cache_line_bytes);
}

fn alignEveryRow(allocator: std.mem.Allocator, lines: [][]const u8, offset: u6) !void {
    var storage_bytes: usize = offset;
    for (lines) |line| storage_bytes += rowStride(line.len);
    const storage = try allocator.alignedAlloc(u8, .@"64", storage_bytes);
    var position: usize = offset;
    for (lines) |*line| {
        const source = line.*;
        const dest = storage[position..][0..source.len];
        @memcpy(dest, source);
        line.* = dest;
        position += rowStride(source.len);
    }
}

noinline fn verifyRowOffsets(lines: []const []const u8, offset: u6) !usize {
    var verified: usize = 0;
    for (lines) |line| {
        if (@intFromPtr(line.ptr) % cache_line_bytes != offset) return error.UnexpectedRowOffset;
        verified += 1;
    }
    return verified;
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);
    if (args.len < 4 or args.len > 6) return error.ExpectedLineBankRoundsIterationsAndOptionalOffset;
    const row_offset: ?u6 = if (args.len == 6) blk: {
        if (!std.mem.eql(u8, args[4], "--row-offset")) return error.ExpectedRowOffsetFlag;
        break :blk try std.fmt.parseUnsigned(u6, args[5], 10);
    } else null;
    const rounds = try std.fmt.parseUnsigned(usize, args[2], 10);
    const iterations = try std.fmt.parseUnsigned(usize, args[3], 10);
    if (iterations == 0) return error.ExpectedPositiveIterations;

    const data = try std.Io.Dir.cwd().readFileAlloc(init.io, args[1], allocator, .limited(8 << 20));
    const lines = try line_bank.parse(allocator, data);
    if (row_offset) |offset| {
        try alignEveryRow(allocator, lines, offset);
    } else if (args.len == 5) {
        const offset = try std.fmt.parseUnsigned(u6, args[4], 10);
        try alignFirstLine(allocator, data, lines, offset);
    }
    const rows_offset_verified: ?usize = if (row_offset) |offset| try verifyRowOffsets(lines, offset) else null;
    var bytes: usize = 0;
    var expected: usize = 0;
    for (lines, 0..) |line, index| {
        const count = scalar(line);
        bytes += line.len;
        expected += count;
        for (kernels.modes) |mode| {
            if (kernels.entry(mode)(line.ptr, line.len) != count) {
                std.debug.print("{s} disagreed with the scalar reference at line {d}\n", .{ @tagName(mode), index });
                return error.IncorrectCount;
            }
        }
    }

    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    const writer = &stdout.interface;
    try emit(writer, .{
        .type = "metadata",
        .calls = lines.len,
        .bytes = bytes,
        .expected = expected,
        .rounds = rounds,
        .iterations = iterations,
        .current_lanes = kernels.current_lanes,
        .previous_lanes = kernels.previous_lanes,
        .first_line_offset = @intFromPtr(lines[0].ptr) % cache_line_bytes,
        .row_offset = row_offset,
        .rows_offset_verified = rows_offset_verified,
    });
    const expected_batch = try std.math.mul(usize, expected, iterations);
    for (0..rounds) |round| for (0..kernels.modes.len) |position| {
        const order = if (round % 2 == 0) position else kernels.modes.len - 1 - position;
        const mode = kernels.modes[(round / 2 + order) % kernels.modes.len];
        const run = kernels.entry(mode);
        const start = std.Io.Clock.awake.now(init.io);
        const result = batch(run, lines, iterations);
        const duration = start.durationTo(std.Io.Clock.awake.now(init.io)).nanoseconds;
        if (result != expected_batch) return error.IncorrectTimedCount;
        try emit(writer, .{
            .type = "sample",
            .mode = mode,
            .round = round,
            .position = position,
            .iterations = iterations,
            .ns = duration,
            .result = result,
        });
    };
    try writer.flush();
}
