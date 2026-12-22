const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");
const imx = @import("imx_rgb8");

const D = z.Block(u8, .{ .fixed = 16 });
const Palette = [3][64]u8;
const x86 = builtin.cpu.arch == .x86_64;
const Mode = if (x86)
    enum { imx, highway, highway_gather, zev_before, zev_avx2, zev_packed }
else
    enum { imx, per_lane, tbl1, tbl2_tbl4 };

extern fn zev_palette_highway([*]const u8, usize, *const Palette, usize, [*]u8) void;
extern fn zev_palette_highway_gather([*]const u8, usize, *const imx.RgbWordLookup, [*]u8) void;

inline fn expandAvx2(comptime zev: type, comptime lanes: usize, indices: []const u8, table: *const Palette, out: []u8) void {
    const W = zev.Block(u8, .{ .fixed = 32 });
    const low = [3]W.V{ W.load(&table[0]), W.load(&table[1]), W.load(&table[2]) };
    const high = if (lanes == 32) undefined else [3]W.V{ W.load(table[0][32..]), W.load(table[1][32..]), W.load(table[2][32..]) };
    var chunks = W.chunks(indices.len);
    while (chunks.full()) |chunk| {
        const index = chunk.load(indices);
        var rgb: [3]W.V = undefined;
        inline for (&rgb, low, 0..) |*channel, a, i| {
            channel.* = if (lanes == 32) W.tableLookup(a, index) else W.tableLookup2(a, high[i], index);
        }
        chunk.storeInterleaved(3, out, rgb);
    }
    if (chunks.tail()) |tail| expandTail(indices, table, out, tail.offset, lanes);
}

inline fn expandTail(indices: []const u8, table: *const Palette, out: []u8, start: usize, limit: usize) void {
    for (indices[start..], start..) |index, i| {
        out[i * 3 ..][0..3].* = if (index < limit)
            .{ table[0][index], table[1][index], table[2][index] }
        else
            .{ 0, 0, 0 };
    }
}

inline fn lookup(comptime lanes: usize, comptime mode: Mode, table: *const [64]u8, indices: D.V) D.V {
    if (mode == .per_lane) {
        var result: [16]u8 = @splat(0);
        for (@as([16]u8, indices), 0..) |index, lane| {
            if (index < lanes) result[lane] = table[index];
        }
        return result;
    }
    if (mode == .tbl1 or lanes == 16) {
        var result: D.V = @splat(0);
        inline for (0..lanes / 16) |part| {
            result |= D.tableLookup(D.load(table[16 * part ..]), indices -% D.splat(16 * part));
        }
        return result;
    }
    // The PNG loop needs 16 output pixels per NEON ST3. Compute 16 lookups
    // against the wider table, with no scalar table loads in the inner loop.
    if (lanes == 32) return D.tableLookup2(D.load(table), D.load(table[16..]), indices);
    const Wide = z.Block(u8, .{ .fixed = 32 });
    const offsets = @shuffle(u8, indices, indices, blk: {
        var mask: [32]i32 = @splat(-1);
        for (0..16) |i| mask[i] = @intCast(i);
        break :blk mask;
    });
    const rgb = Wide.tableLookup2(Wide.load(table), Wide.load(table[32..]), offsets);
    return @shuffle(u8, rgb, undefined, @Vector(16, i32){ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 });
}

noinline fn expand(comptime mode: Mode, indices: []const u8, table: *const Palette, words: *const imx.RgbWordLookup, palette_len: usize, out: []u8) void {
    if (mode == .imx) return imx.expandRgbWords(indices, words, out);
    if (x86) {
        if (mode == .highway) return zev_palette_highway(indices.ptr, indices.len, table, palette_len, out.ptr);
        if (mode == .highway_gather) return zev_palette_highway_gather(indices.ptr, indices.len, words, out.ptr);
        if (mode == .zev_packed) return @import("packed_avx2.zig").expand(indices, words, out);
        const zev = if (mode == .zev_before) @import("zev_before") else z;
        if (palette_len <= 32) return expandAvx2(zev, 32, indices, table, out);
        return expandAvx2(zev, 64, indices, table, out);
    }
    if (palette_len <= 16) return expandWidth(16, mode, indices, table, out);
    if (palette_len <= 32) return expandWidth(32, mode, indices, table, out);
    return expandWidth(64, mode, indices, table, out);
}

inline fn expandWidth(comptime lanes: usize, comptime mode: Mode, indices: []const u8, table: *const Palette, out: []u8) void {
    var chunks = D.chunks(indices.len);
    while (chunks.full()) |chunk| {
        const index = chunk.load(indices);
        chunk.storeInterleaved(3, out, .{
            lookup(lanes, mode, &table[0], index),
            lookup(lanes, mode, &table[1], index),
            lookup(lanes, mode, &table[2], index),
        });
    }
    if (chunks.tail()) |tail| expandTail(indices, table, out, tail.offset, lanes);
}

noinline fn prepare(comptime mode: Mode, palette: []const u8, table: *Palette, words: *imx.RgbWordLookup) !void {
    if (mode == .imx or (x86 and (mode == .highway_gather or mode == .zev_packed))) {
        try imx.fillRgbWordLookup(palette, words);
    } else {
        table.* = @splat(@splat(0));
        for (0..palette.len / 3) |i| {
            inline for (0..3) |channel| table[channel][i] = palette[i * 3 + channel];
        }
    }
}

fn clock() u64 {
    var ts: std.c.timespec = undefined;
    if (std.c.clock_gettime(.MONOTONIC, &ts) != 0) unreachable;
    return @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec));
}

fn measure(comptime mode: Mode, comptime prep: bool, palette: []const u8, indices: []const u8, out: []u8, iterations: usize) !u64 {
    var table: Palette = undefined;
    var words: imx.RgbWordLookup = undefined;
    try prepare(mode, palette, &table, &words);
    const started = clock();
    for (0..iterations) |_| {
        if (prep) try prepare(mode, palette, &table, &words);
        expand(mode, indices, &table, &words, palette.len / 3, out);
        std.mem.doNotOptimizeAway(out.ptr);
    }
    return clock() - started;
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 4) return error.ExpectedPaletteAndIndicesAndRounds;
    const allocator = init.arena.allocator();
    const dir = std.Io.Dir.cwd();
    const palette = try dir.readFileAlloc(init.io, args[1], allocator, .limited(64 * 3));
    if (palette.len == 0 or palette.len % 3 != 0) return error.InvalidPalette;
    const data = try dir.readFileAlloc(init.io, args[2], allocator, .limited(64 << 20));
    const rounds = try std.fmt.parseInt(usize, args[3], 10);
    const misaligned = try allocator.alloc(u8, data.len + 1);
    const indices = misaligned[1..];
    @memcpy(indices, data);
    const expected = try allocator.alloc(u8, indices.len * 3);
    for (indices, 0..) |index, i| {
        const offset = @as(usize, index) * 3;
        expected[i * 3 ..][0..3].* = if (offset < palette.len) palette[offset..][0..3].* else .{ 0, 0, 0 };
    }
    const storage = try allocator.alloc(u8, expected.len + 2);
    @memset(storage, 0xa5);
    const out = storage[1..][0..expected.len];
    var stdout_buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buffer);
    const writer = &stdout.interface;
    const modes = comptime std.meta.tags(Mode);
    const iterations = @max(2, @min(20_000, 4_194_304 / @max(16, indices.len)));
    inline for (.{ false, true }) |prep| {
        for (0..rounds) |round| for (0..modes.len) |position| {
            const mode = modes[(round / 2 + if (round % 2 == 0) position else modes.len - 1 - position) % modes.len];
            for (out, expected) |*byte, value| byte.* = ~value;
            const elapsed = switch (mode) {
                inline else => |which| try measure(which, prep, palette, indices, out, iterations),
            };
            if (!std.mem.eql(u8, out, expected) or storage[0] != 0xa5 or storage[storage.len - 1] != 0xa5)
                return error.OutputMismatch;
            try std.json.Stringify.value(.{ .round = round, .mode = @tagName(mode), .prepare = prep, .iterations = iterations, .ns = elapsed }, .{}, writer);
            try writer.writeByte('\n');
        };
    }
    try writer.flush();
}
