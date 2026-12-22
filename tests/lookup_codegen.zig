const std = @import("std");
const z = @import("zev");

fn apply(comptime n: usize, comptime two: bool) type {
    return struct {
        fn run(a: *const [n]u8, b: *const [n]u8, indices: *const [n]u8, out: *[n]u8) callconv(.c) void {
            const D = z.Block(u8, .{ .fixed = n });
            out.* = if (two) D.tableLookup2(a.*, b.*, indices.*) else D.tableLookup(a.*, indices.*);
        }
    };
}

const cases = .{
    .{ 16, false, "zev_lookup16" },
    .{ 32, false, "zev_lookup32" },
    .{ 64, false, "zev_lookup64" },
    .{ 16, true, "zev_lookup2x16" },
    .{ 32, true, "zev_lookup2x32" },
    .{ 64, true, "zev_lookup2x64" },
};

comptime {
    for (cases) |case| @export(&apply(case[0], case[1]).run, .{ .name = case[2] });
}

pub fn main() !void {
    inline for (cases) |case| {
        const n = case[0];
        var entry = &apply(n, case[1]).run;
        const run = @as(*volatile @TypeOf(entry), &entry).*;
        var a: [n]u8 = undefined;
        var b: [n]u8 = undefined;
        for (&a, &b, 0..) |*x, *y, i| {
            x.* = @intCast(i + 1);
            y.* = @intCast(i + 129);
        }
        for (0..256) |start| {
            var offsets: [n]u8 = undefined;
            for (&offsets, 0..) |*offset, i| offset.* = @truncate(start + i);
            var out: [n]u8 = undefined;
            std.mem.doNotOptimizeAway(&offsets);
            run(&a, &b, &offsets, &out);
            for (offsets, out) |offset, actual| {
                const expected: u8 = if (offset < n) a[offset] else if (case[1] and offset < 2 * n) b[offset - n] else 0;
                if (actual != expected) return error.WrongLookup;
            }
        }
    }
    std.debug.print("lookup symbols={d} inputs={d} all_indices=passed\n", .{ cases.len, cases.len * 256 });
}
