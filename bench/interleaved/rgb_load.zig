const std = @import("std");
const zev = @import("zev");
const zev_previous = @import("zev_previous");

const Mode = enum { zev, previous_a, previous_b, highway };
const modes = std.meta.tags(Mode);
const alignment = 64;

fn Scalar(comptime T: type) type {
    return struct {
        noinline fn tail(noalias src: [*]const T, count: usize, noalias red: [*]T, noalias green: [*]T, noalias blue: [*]T) callconv(.c) void {
            for (0..count) |i| {
                red[i] = src[3 * i];
                green[i] = src[3 * i + 1];
                blue[i] = src[3 * i + 2];
            }
        }
    };
}

fn Kernel(comptime T: type, comptime vector_bytes: usize) type {
    return struct {
        const Entry = *const fn (noalias [*]const T, usize, noalias [*]T, noalias [*]T, noalias [*]T) callconv(.c) void;
        const highway = @extern(Entry, .{
            .name = if (vector_bytes == 16) "rgb_load_highway_u8x16" else "rgb_load_highway_" ++ @typeName(T),
        });

        fn load(comptime library: type, noalias src: [*]const T, count: usize, noalias red: [*]T, noalias green: [*]T, noalias blue: [*]T) void {
            const D = library.Block(T, .{ .fixed = vector_bytes / @sizeOf(T) });
            var i: usize = 0;
            while (count - i >= D.N) : (i += D.N) {
                const planes = D.loadInterleaved(3, src[3 * i ..][0 .. 3 * D.N]);
                D.store(red[i..][0..D.N], planes[0]);
                D.store(green[i..][0..D.N], planes[1]);
                D.store(blue[i..][0..D.N], planes[2]);
            }
            if (i != count) Scalar(T).tail(src + 3 * i, count - i, red + i, green + i, blue + i);
        }

        noinline fn current(noalias src: [*]const T, count: usize, noalias red: [*]T, noalias green: [*]T, noalias blue: [*]T) align(64) callconv(.c) void {
            load(zev, src, count, red, green, blue);
        }

        noinline fn previous(noalias src: [*]const T, count: usize, noalias red: [*]T, noalias green: [*]T, noalias blue: [*]T) align(64) callconv(.c) void {
            load(zev_previous, src, count, red, green, blue);
        }

        fn entry(mode: Mode) Entry {
            return switch (mode) {
                .zev => current,
                .previous_a, .previous_b => previous,
                .highway => highway,
            };
        }
    };
}

comptime {
    @export(&Scalar(u8).tail, .{ .name = "rgb_load_tail_u8" });
    @export(&Scalar(u16).tail, .{ .name = "rgb_load_tail_u16" });
}

fn Guarded(comptime T: type) type {
    return struct {
        const Self = @This();
        const guard = alignment / @sizeOf(T);
        const sentinel: T = 0xa5;

        storage: []T,
        payload: []T,
        first: usize,

        fn init(allocator: std.mem.Allocator, length: usize, offset: usize) !Self {
            const first = guard + offset;
            const storage = try allocator.alignedAlloc(T, .@"64", try std.math.add(usize, length, first + guard));
            @memset(storage, sentinel);
            return .{ .storage = storage, .payload = storage[first..][0..length], .first = first };
        }

        fn guardsIntact(self: Self) bool {
            return std.mem.allEqual(T, self.storage[0..self.first], sentinel) and
                std.mem.allEqual(T, self.storage[self.first + self.payload.len ..], sentinel);
        }
    };
}

fn measure(comptime T: type, comptime vector_bytes: usize, init: std.process.Init, length: usize, rounds: usize, offset: usize) !void {
    const K = Kernel(T, vector_bytes);
    const allocator = init.arena.allocator();
    const SampleBuffer = Guarded(T);
    const packed_len = try std.math.mul(usize, length, 3);
    const bytes = try std.math.mul(usize, packed_len, @sizeOf(T));
    const input = try SampleBuffer.init(allocator, packed_len, offset);
    const output = [3]SampleBuffer{
        try SampleBuffer.init(allocator, length, offset),
        try SampleBuffer.init(allocator, length, offset),
        try SampleBuffer.init(allocator, length, offset),
    };
    var rng = std.Random.DefaultPrng.init(0x45ce);
    for (input.payload) |*value| value.* = rng.random().int(T);
    const original = try allocator.dupe(T, input.payload);
    const expected = try allocator.alloc(T, packed_len);
    for (0..3) |channel| {
        for (expected[channel * length ..][0..length], 0..) |*value, i| value.* = original[3 * i + channel];
    }
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(std.mem.sliceAsBytes(expected), &digest, .{});
    const checksum = std.fmt.bytesToHex(digest, .lower);
    const line_offsets = [4]usize{
        @intFromPtr(input.payload.ptr) % alignment,
        @intFromPtr(output[0].payload.ptr) % alignment,
        @intFromPtr(output[1].payload.ptr) % alignment,
        @intFromPtr(output[2].payload.ptr) % alignment,
    };
    const iterations = @max(4, @min(100_000, (4 << 20) / bytes));
    var buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buf);
    for (0..@max(rounds, 1)) |round| for (0..modes.len) |position| {
        const mode = modes[(round / 2 + if (round % 2 == 0) position else modes.len - 1 - position) % modes.len];
        const run = K.entry(mode);
        for (output, 0..) |plane, channel| {
            for (plane.payload, expected[channel * length ..][0..length]) |*dst, value| dst.* = ~value;
        }

        const repetitions = if (rounds == 0) 1 else iterations;
        const start = if (rounds != 0) std.Io.Clock.Timestamp.now(init.io, .awake) else undefined;
        for (0..repetitions) |_| {
            run(input.payload.ptr, length, output[0].payload.ptr, output[1].payload.ptr, output[2].payload.ptr);
            asm volatile ("" ::: .{ .memory = true });
        }
        const elapsed = if (rounds != 0)
            start.durationTo(std.Io.Clock.Timestamp.now(init.io, .awake)).raw.toNanoseconds()
        else
            0;

        if (!input.guardsIntact() or !std.mem.eql(T, original, input.payload)) return error.InputOrGuardModified;
        for (output, 0..) |plane, channel| {
            if (!plane.guardsIntact()) return error.OutputGuardModified;
            if (!std.mem.eql(T, expected[channel * length ..][0..length], plane.payload)) return error.WrongOutput;
        }
        if (rounds != 0) {
            try std.json.Stringify.value(.{
                .mode = @tagName(mode),
                .round = round,
                .position = position,
                .iterations = repetitions,
                .ns = elapsed,
                .vector_bytes = vector_bytes,
                .line_offsets = line_offsets,
                .output_sha256 = checksum,
                .output_verified = true,
            }, .{}, &stdout.interface);
            try stdout.interface.writeByte('\n');
        }
    };
    try stdout.interface.flush();
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 5 or args.len > 6) return error.ExpectedTypeLengthRoundsOffsetAndOptionalVectorBytes;
    const length = try std.fmt.parseUnsigned(usize, args[2], 10);
    const rounds = try std.fmt.parseUnsigned(usize, args[3], 10);
    const offset = try std.fmt.parseUnsigned(usize, args[4], 10);
    const vector_bytes = if (args.len == 6) try std.fmt.parseUnsigned(usize, args[5], 10) else 32;
    if (length == 0 or offset > 1) return error.InvalidLengthOrOffset;
    if (vector_bytes == 16 and std.mem.eql(u8, args[1], "u8")) return measure(u8, 16, init, length, rounds, offset);
    if (vector_bytes != 32) return error.UnsupportedTypeOrVectorWidth;
    if (std.mem.eql(u8, args[1], "u8")) return measure(u8, 32, init, length, rounds, offset);
    if (std.mem.eql(u8, args[1], "u16")) return measure(u16, 32, init, length, rounds, offset);
    return error.InvalidType;
}
