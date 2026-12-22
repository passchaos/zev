const std = @import("std");
const zev = @import("zev");
const previous_zev = @import("zev_previous");
const Mode = enum { scalar, highway, highway2, highway4, zev_native, previous_a, previous_b };
const has_previous = @hasDecl(previous_zev, "minMaxInt");

fn Kernel(comptime T: type) type {
    return struct {
        pub const Entry = *const fn ([*]const T, usize, *[2]T) callconv(.c) void;
        pub const highway = @extern(Entry, .{ .name = "highway_" ++ @typeName(T) });
        pub const highway2 = @extern(Entry, .{ .name = "highway2_" ++ @typeName(T) });
        pub const highway4 = @extern(Entry, .{ .name = "highway4_" ++ @typeName(T) });

        pub noinline fn scalar(ptr: [*]const T, len: usize, out: *[2]T) callconv(.c) void {
            var lo = ptr[0];
            var hi = lo;
            for (ptr[1..len]) |value| {
                lo = @min(lo, value);
                hi = @max(hi, value);
            }
            out.* = .{ lo, hi };
        }

        pub noinline fn native(ptr: [*]const T, len: usize, out: *[2]T) align(64) callconv(.c) void {
            const result = zev.minMaxInt(T, ptr[0..len]).?;
            out.* = .{ result.minimum, result.maximum };
        }

        pub noinline fn previous(ptr: [*]const T, len: usize, out: *[2]T) align(64) callconv(.c) void {
            const result = previous_zev.minMaxInt(T, ptr[0..len]).?;
            out.* = .{ result.minimum, result.maximum };
        }
    };
}

fn measure(comptime T: type, init: std.process.Init, len: usize, rounds: usize, element_offset: usize) !void {
    const K = Kernel(T);
    const storage = try init.arena.allocator().alignedAlloc(T, .@"64", try std.math.add(usize, len, element_offset));
    const data = storage[element_offset..];
    var rand = std.Random.DefaultPrng.init(0x45ce);
    for (data) |*value| value.* = rand.random().int(T);
    var expected: [2]T = undefined;
    K.scalar(data.ptr, len, &expected);
    var buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buf);
    const modes = comptime blk: {
        const tags = std.meta.tags(Mode);
        break :blk if (has_previous) tags else tags[0..@intFromEnum(Mode.previous_a)];
    };
    const iterations = @max(8, @min(100_000, 4_194_304 / len));
    for (0..rounds) |round| for (0..modes.len) |position| {
        const mode = modes[(round / 2 + if (round % 2 == 0) position else modes.len - 1 - position) % modes.len];
        const run: K.Entry = switch (mode) {
            .scalar => K.scalar,
            .highway => K.highway,
            .highway2 => K.highway2,
            .highway4 => K.highway4,
            .zev_native => K.native,
            .previous_a, .previous_b => if (has_previous) K.previous else unreachable,
        };
        var result: [2]T = undefined;
        const start = std.Io.Clock.Timestamp.now(init.io, .awake);
        for (0..iterations) |_| {
            run(data.ptr, data.len, &result);
            std.mem.doNotOptimizeAway(&result);
        }
        const elapsed = start.durationTo(std.Io.Clock.Timestamp.now(init.io, .awake)).raw.toNanoseconds();
        if (!std.mem.eql(T, &result, &expected)) return error.WrongExtrema;
        try std.json.Stringify.value(.{
            .mode = @tagName(mode),
            .round = round,
            .iterations = iterations,
            .ns = elapsed,
            .minimum = result[0],
            .maximum = result[1],
            .line_offset = @intFromPtr(data.ptr) % 64,
        }, .{}, &stdout.interface);
        try stdout.interface.writeByte('\n');
    };
    try stdout.interface.flush();
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 4 or args.len > 5) return error.ExpectedTypeSizeRoundsAndOptionalOffset;
    const len = try std.fmt.parseInt(usize, args[2], 10);
    const rounds = try std.fmt.parseInt(usize, args[3], 10);
    const element_offset = if (args.len == 5) try std.fmt.parseInt(usize, args[4], 10) else 1;
    if (len == 0 or rounds == 0) return error.InvalidSize;
    if (std.mem.eql(u8, args[1], "i32")) return measure(i32, init, len, rounds, element_offset);
    if (std.mem.eql(u8, args[1], "u8")) return measure(u8, init, len, rounds, element_offset);
    if (std.mem.eql(u8, args[1], "u16")) return measure(u16, init, len, rounds, element_offset);
    return error.InvalidType;
}
