const std = @import("std");
const builtin = @import("builtin");
const layout = @import("layout_examples");
const z = @import("zev");

extern fn zev_layout_highway([*]const u8, usize, [*]u8, usize) usize;
extern fn zev_layout_fearless([*]const u8, usize, [*]u8, usize) usize;
const Entry = *const fn ([*]const u8, usize, [*]u8, usize) callconv(.c) usize;
const Mode = enum { zig_auto, zev, interleaved, packed_tail, highway, fearless };
const mode_count = @typeInfo(Mode).@"enum".fields.len;

noinline fn zev(src: [*]const u8, len: usize, dst: [*]u8, capacity: usize) callconv(.c) usize {
    return layout.swapRgba(src[0..len], dst[0..capacity]);
}

noinline fn zigAuto(src: [*]const u8, len: usize, dst: [*]u8, capacity: usize) callconv(.c) usize {
    const frames = @min(len, capacity) / 4;
    for (0..frames) |i| {
        const pixel = src[i * 4 ..][0..4].*;
        dst[i * 4 ..][0..4].* = .{ pixel[2], pixel[1], pixel[0], pixel[3] };
    }
    return frames * 4;
}

fn entry(mode: Mode) Entry {
    return switch (mode) {
        .zig_auto => zigAuto,
        .zev => zev,
        .packed_tail => packedTail,
        .interleaved => interleaved,
        .highway => zev_layout_highway,
        .fearless => zev_layout_fearless,
    };
}

noinline fn interleaved(src: [*]const u8, len: usize, dst: [*]u8, capacity: usize) callconv(.c) usize {
    const bytes = @min(len, capacity) / 4 * 4;
    const Channels = z.Block(u8, .{ .fixed = 16 });
    const D = z.Block(u8, .{ .fixed = 16 });
    const indices = [16]usize{ 2, 1, 0, 3, 6, 5, 4, 7, 10, 9, 8, 11, 14, 13, 12, 15 };
    var i: usize = 0;
    while (bytes - i >= 64) : (i += 64) {
        var planes = Channels.loadInterleaved(4, src[i..][0..64]);
        std.mem.swap(Channels.V, &planes[0], &planes[2]);
        Channels.storeInterleaved(4, dst[i..][0..64], planes);
    }
    while (bytes - i >= 16) : (i += 16) {
        D.store(dst[i..][0..16], D.shuffle(D.load(src[i..][0..16]), indices));
    }
    while (i < bytes) : (i += 4) {
        const value = std.mem.readInt(u32, src[i..][0..4], .little);
        std.mem.writeInt(u32, dst[i..][0..4], std.math.rotr(u32, @byteSwap(value), 8), .little);
    }
    return bytes;
}

noinline fn packedTail(src: [*]const u8, len: usize, dst: [*]u8, capacity: usize) callconv(.c) usize {
    const bytes = @min(len, capacity) / 4 * 4;
    const full = bytes / 64 * 64;
    _ = interleaved(src, full, dst, full);
    var i = full;
    while (i < bytes) : (i += 4) {
        const value = std.mem.readInt(u32, src[i..][0..4], .little);
        std.mem.writeInt(u32, dst[i..][0..4], std.math.rotr(u32, @byteSwap(value), 8), .little);
    }
    return bytes;
}

fn emit(writer: *std.Io.Writer, value: anytype) !void {
    try std.json.Stringify.value(value, .{}, writer);
    try writer.writeByte('\n');
}

fn verify(src: []const u8, out: []const u8) !void {
    for (out, 0..) |value, i| {
        const channel = i % 4;
        const expected = src[
            i - channel + switch (channel) {
                0 => @as(usize, 2),
                2 => 0,
                else => channel,
            }
        ];
        if (value != expected) return error.IncorrectOutput;
    }
}

pub fn main(init: std.process.Init) !void {
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    const writer = &stdout.interface;
    const rounds = 20;
    for ([_]usize{ 0, 4, 60, 64, 68, 252, 256, 260, 4096, 65536, 1048576 }) |len| {
        const input_memory = try init.gpa.alloc(u8, len + 2);
        defer init.gpa.free(input_memory);
        const output_memory = try init.gpa.alloc(u8, len + 2);
        defer init.gpa.free(output_memory);
        const src = input_memory[1..][0..len];
        const out = output_memory[1..][0..len];
        for (src, 0..) |*byte, i| byte.* = @truncate(i * 37 + 13);
        @memset(output_memory, 0xcc);
        const iterations = @max(1, @min(200_000, (4 << 20) / @max(1, len)));
        try emit(writer, .{ .type = "metadata", .kernel = "swapRgba", .length = len, .rounds = rounds, .iterations = iterations, .modes = std.meta.fieldNames(Mode), .compiler = builtin.zig_version_string, .backend = @tagName(builtin.zig_backend), .cpu = builtin.cpu.model.name, .output_validation = true, .abi = "same_noinline_c_slice_expansion" });
        for (0..mode_count) |index| {
            const mode: Mode = @enumFromInt(index);
            if (entry(mode)(src.ptr, len, out.ptr, len) != len) return error.IncorrectResult;
            try verify(src, out);
        }
        for (0..rounds) |round| for (0..mode_count) |position| {
            const selected = (round + if (round % 2 == 0) position else mode_count - 1 - position) % mode_count;
            const mode: Mode = @enumFromInt(selected);
            const call = entry(mode);
            const before = std.Io.Clock.now(.awake, init.io).nanoseconds;
            var result: usize = 0;
            for (0..iterations) |_| {
                asm volatile (""
                    :
                    : [src] "r" (src.ptr),
                      [dst] "r" (out.ptr),
                    : .{ .memory = true });
                result += call(src.ptr, len, out.ptr, len);
            }
            const elapsed = std.Io.Clock.now(.awake, init.io).nanoseconds - before;
            if (result != len * iterations or output_memory[0] != 0xcc or output_memory[len + 1] != 0xcc) return error.IncorrectTimedResult;
            try verify(src, out);
            try emit(writer, .{ .type = "sample", .length = len, .round = round, .position = position, .mode = mode, .ns = elapsed, .iterations = iterations, .result = result, .output_verified = true });
        };
    }
    try writer.flush();
}
