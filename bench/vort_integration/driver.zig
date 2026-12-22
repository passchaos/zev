const std = @import("std");
const vort = @import("vort");
const options = @import("integration_options");

const Operation = enum { gzip, vhdx_open, vhdx_read };
const KiB = 1024;

fn gzipSize(input: []const u8) !usize {
    if (input.len < 18) return error.TruncatedFixture;
    const size = std.mem.readInt(u32, input[input.len - 4 ..][0..4], .little);
    if (size > 32 * 1024 * KiB) return error.OversizedFixture;
    return size;
}

fn sha(bytes: []const u8) [64]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

fn observed(comptime name: []const u8) usize {
    if (!options.observe_crc) return 0;
    const crc = @import("zev_format_crc");
    return crc.observed(@field(crc.Kernel, name), .base);
}

fn verify(allocator: std.mem.Allocator, writer: *std.Io.Writer, op: Operation, input: []u8) !void {
    if (op == .gzip) {
        const output = try allocator.alloc(u8, try gzipSize(input));
        if (try vort.deflate.decodeGzipStored(input, output) != output.len) return error.IncorrectOutputSize;
        const calls = observed("ieee");
        const digest = sha(output);
        // Corrupt only the stored checksum, leaving payload and lengths intact.
        input[input.len - 8] ^= 1;
        if (vort.deflate.decodeGzipStored(input, output)) |_| return error.BadTrailerAccepted else |err| {
            if (err != error.ChecksumMismatch) return err;
        }
        try std.json.Stringify.value(.{ .output_size = output.len, .sha256 = &digest, .calls = calls, .rejected = "ChecksumMismatch" }, .{}, writer);
    } else {
        const image = try vort.vhdx.parse(input, .{});
        const calls = observed("castagnoli");
        const output = try image.decodeAllocLimited(allocator, 32 * 1024 * KiB);
        const digest = sha(output);
        if (output.len < 4 * KiB) return error.ShortVhdxFixture;
        var prefix: [4 * KiB]u8 = undefined;
        try image.readRangeInto(0, &prefix);
        if (!std.mem.eql(u8, &prefix, output[0..prefix.len])) return error.WrongVhdxRange;
        // Both header copies have to fail their checksum for open to reject.
        input[64 * KiB + 4] ^= 1;
        input[128 * KiB + 4] ^= 1;
        if (vort.vhdx.parse(input, .{})) |_| return error.BadVhdxHeadersAccepted else |err| {
            if (err != error.InvalidVhdx) return err;
        }
        input[64 * KiB + 4] ^= 1;
        input[128 * KiB + 4] ^= 1;
        // The first region table has an independent copy at 256 KiB.
        input[192 * KiB + 4] ^= 1;
        input[256 * KiB + 4] ^= 1;
        if (vort.vhdx.parse(input, .{})) |_| return error.BadVhdxRegionsAccepted else |err| {
            if (err != error.InvalidVhdx) return err;
        }
        try std.json.Stringify.value(.{
            .output_size = output.len,
            .sha256 = &digest,
            .calls = calls,
            .header = image.header,
            .regions = image.regions,
            .metadata = image.metadata,
            .rejected = .{ .headers = "InvalidVhdx", .regions = "InvalidVhdx" },
        }, .{}, writer);
    }
}

noinline fn run(comptime op: Operation, input: []const u8, output: []u8) !u64 {
    std.mem.doNotOptimizeAway(input.ptr);
    switch (op) {
        .gzip => {
            const written = try vort.deflate.decodeGzipStored(input, output);
            std.mem.doNotOptimizeAway(output.ptr);
            return written;
        },
        .vhdx_open, .vhdx_read => {
            const image = try vort.vhdx.parse(input, .{});
            if (op == .vhdx_read) {
                try image.readRangeInto(0, output);
                std.mem.doNotOptimizeAway(output.ptr);
            }
            return image.header.sequence_number +% image.metadata.virtual_disk_size;
        },
    }
}

fn measure(io: std.Io, allocator: std.mem.Allocator, writer: *std.Io.Writer, comptime op: Operation, input: []const u8, iterations: usize) !void {
    const output = try allocator.alloc(u8, if (op == .gzip) try gzipSize(input) else 4 * KiB);
    const expected = try run(op, input, output);
    var result: u64 = 0;
    const start = std.Io.Clock.Timestamp.now(io, .awake);
    for (0..iterations) |_| result +%= try run(op, input, output);
    const elapsed = start.durationTo(std.Io.Clock.Timestamp.now(io, .awake)).raw.toNanoseconds();
    if (result != expected *% iterations) return error.UnstableFormatResult;
    try std.json.Stringify.value(.{ .iterations = iterations, .elapsed_ns = elapsed, .result = result }, .{}, writer);
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);
    if (args.len < 4 or args.len > 5) return error.ExpectedModeOperationPath;
    const op = std.meta.stringToEnum(Operation, args[2]) orelse return error.UnknownOperation;
    const input = try std.Io.Dir.cwd().readFileAlloc(init.io, args[3], allocator, .limited(32 * 1024 * KiB));
    if (std.mem.eql(u8, args[1], "encode") and op == .gzip and args.len == 5) {
        const wire = try vort.deflate.encodeGzipStoredAlloc(allocator, input);
        try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = args[4], .data = wire });
        return;
    }
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    const writer = &stdout.interface;
    if (std.mem.eql(u8, args[1], "verify") and args.len == 4) {
        try verify(allocator, writer, op, input);
    } else if (std.mem.eql(u8, args[1], "measure") and args.len == 5 and !options.observe_crc) {
        const iterations = try std.fmt.parseInt(usize, args[4], 10);
        switch (op) {
            inline else => |operation| try measure(init.io, allocator, writer, operation, input, iterations),
        }
    } else return error.UnknownMode;
    try writer.writeByte('\n');
    try writer.flush();
}
