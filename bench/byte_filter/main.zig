const std = @import("std");
const builtin = @import("builtin");
const current = @import("zev");

const x86 = builtin.cpu.arch == .x86_64;
const Mode = if (x86) enum { scalar, portable, adaptive, highway, highway32, highway32_scratch, portable_b } else enum { scalar, portable, neon, highway };
const Result = current.FilterResult;
const Entry = *const fn ([*]const u8, usize, [*]u8, usize, *usize) callconv(.c) usize;

extern fn zev_filter_highway([*]const u8, usize, [*]u8, usize, *usize) usize;
extern fn zev_filter_highway32([*]const u8, usize, [*]u8, usize, *usize) usize;
extern fn zev_filter_highway32_scratch([*]const u8, usize, [*]u8, usize, *usize) usize;

fn isKept(comptime D: type, x: D.V) D.Mask {
    return D.ne(x, D.splat(' ')).andWith(D.gt(x -% D.splat('\t'), D.splat('\r' - '\t')));
}

fn scalar(src: []const u8, dst: []u8) Result {
    var written: usize = 0;
    for (src, 0..) |byte, i| {
        if (std.ascii.isWhitespace(byte)) continue;
        if (written == dst.len) return .{ .consumed = i, .written = written };
        dst[written] = byte;
        written += 1;
    }
    return .{ .consumed = src.len, .written = written };
}

export fn zev_filter_scalar(src: [*]const u8, len: usize, dst: [*]u8, cap: usize, consumed: *usize) usize {
    const result = scalar(src[0..len], dst[0..cap]);
    consumed.* = result.consumed;
    return result.written;
}

export fn zev_filter_portable(src: [*]const u8, len: usize, dst: [*]u8, cap: usize, consumed: *usize) usize {
    const baseline = if (x86) @import("zev_before") else current;
    const result = baseline.filterInto(u8, src[0..len], dst[0..cap], isKept);
    consumed.* = result.consumed;
    return result.written;
}

fn filterAdaptive(src: [*]const u8, len: usize, dst: [*]u8, cap: usize, consumed: *usize) callconv(.c) usize {
    const result = current.filterInto(u8, src[0..len], dst[0..cap], isKept);
    consumed.* = result.consumed;
    return result.written;
}

fn filterNeon(input: [*]const u8, len: usize, output: [*]u8, cap: usize, consumed: *usize) callconv(.c) usize {
    const D = current.Block(u8, .{ .fixed = 16 });
    const src = input[0..len];
    const dst = output[0..cap];
    var i: usize = 0;
    var written: usize = 0;
    while (len - i >= D.N) : (i += D.N) {
        const bytes = D.load(src[i..]);
        const mask = isKept(D, bytes);
        const available = cap - written;
        if (available < D.N and mask.count() > available) break;
        written += D.compressStoreNeon(dst[written..], mask, bytes);
    }
    const tail = scalar(src[i..], dst[written..]);
    consumed.* = i + tail.consumed;
    return written + tail.written;
}

comptime {
    if (x86) {
        @export(&filterAdaptive, .{ .name = "zev_filter_adaptive" });
    } else {
        @export(&filterNeon, .{ .name = "zev_filter_neon" });
    }
}

fn entry(mode: Mode) Entry {
    if (x86) return switch (mode) {
        .scalar => zev_filter_scalar,
        .portable, .portable_b => zev_filter_portable,
        .adaptive => filterAdaptive,
        .highway => zev_filter_highway,
        .highway32 => zev_filter_highway32,
        .highway32_scratch => zev_filter_highway32_scratch,
    };
    return switch (mode) {
        .scalar => zev_filter_scalar,
        .portable => zev_filter_portable,
        .neon => filterNeon,
        .highway => zev_filter_highway,
    };
}

fn now(io: std.Io) std.Io.Clock.Timestamp {
    return std.Io.Clock.Timestamp.now(io, .awake);
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 4 or args.len > 5) return error.ExpectedInputCapacityRounds;
    const compare_baseline = args.len == 5;
    if (compare_baseline and (!x86 or !std.mem.eql(u8, args[4], "aa")))
        return error.InvalidComparisonMode;
    const allocator = init.arena.allocator();
    const raw = try std.Io.Dir.cwd().readFileAlloc(init.io, args[1], allocator, .limited(64 << 20));
    const src_storage = try allocator.alloc(u8, raw.len + 1);
    const src = src_storage[1..];
    @memcpy(src, raw);
    const capacity = try std.fmt.parseInt(usize, args[2], 10);
    const rounds = try std.fmt.parseInt(usize, args[3], 10);
    const expected = try allocator.alloc(u8, capacity);
    const result = scalar(src, expected);
    const storage = try allocator.alloc(u8, capacity + 2);
    const dst = storage[1..][0..capacity];
    @memset(storage, 0x8d);
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    const writer = &stdout.interface;
    const tags = comptime std.meta.tags(Mode);
    const modes = if (x86 and !compare_baseline) tags[0 .. tags.len - 1] else tags;
    const iterations = @max(2, @min(100_000, (2 << 20) / @max(src.len, 1)));
    for (0..rounds) |round| for (0..modes.len) |position| {
        const mode = modes[(round / 2 + if (round % 2 == 0) position else modes.len - 1 - position) % modes.len];
        const call = entry(mode);
        @memset(dst, 0x8d);
        var consumed: usize = 0;
        _ = call(src.ptr, src.len, dst.ptr, dst.len, &consumed);
        var written: usize = 0;
        const start = now(init.io);
        for (0..iterations) |_| {
            written = call(src.ptr, src.len, dst.ptr, dst.len, &consumed);
            std.mem.doNotOptimizeAway(dst.ptr);
        }
        const elapsed = start.durationTo(now(init.io)).raw.toNanoseconds();
        if (consumed != result.consumed or written != result.written or
            !std.mem.eql(u8, expected[0..written], dst[0..written]) or
            !std.mem.allEqual(u8, dst[written..], 0x8d) or storage[0] != 0x8d or storage[storage.len - 1] != 0x8d)
            return error.IncorrectFilter;
        try std.json.Stringify.value(.{ .round = round, .mode = @tagName(mode), .iterations = iterations, .ns = elapsed, .consumed = consumed, .written = written }, .{}, writer);
        try writer.writeByte('\n');
    };
    try writer.flush();
}
