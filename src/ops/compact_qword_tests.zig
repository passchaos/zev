const std = @import("std");
const builtin = @import("builtin");
const Block = @import("../block.zig").Block;
const qword = @import("compact_qword_x86.zig");

fn check(comptime T: type) !void {
    const D = Block(T, .{ .fixed = 4 });
    const corpus = [_][4]u64{
        .{ 0, 0x8000000000000000, 0x7ff0000000000001, 0xffffffffffffffff },
        .{ 0xfff8000000001234, 0x7ff800000000beef, 0x1234567887654321, 0x7ff0000000000000 },
    };
    for (corpus) |words| {
        const value: D.V = @bitCast(words);
        for (0..16) |bits| {
            const mask = D.Mask.fromBits(bits);
            var expected: [4]u64 = @splat(0);
            var count: usize = 0;
            for (words, 0..) |word, lane| {
                if (bits & (@as(usize, 1) << @intCast(lane)) != 0) {
                    expected[count] = word;
                    count += 1;
                }
            }
            try std.testing.expectEqual(expected, @as([4]u64, @bitCast(D.compress(mask, value))));
            if (comptime qword.supported(T, 4)) {
                try std.testing.expectEqual(expected, @as([4]u64, @bitCast(D.compressAvx2(mask, value))));
                for (count..9) |capacity| {
                    var output: [9]T = @bitCast(@as([9]u64, @splat(0xa55a55aa12345678)));
                    try std.testing.expectEqual(count, D.compressStoreAvx2(output[0..capacity], mask, value));
                    const actual: [9]u64 = @bitCast(output);
                    try std.testing.expectEqualSlices(u64, expected[0..count], actual[0..count]);
                    for (actual[count..]) |word| try std.testing.expectEqual(@as(u64, 0xa55a55aa12345678), word);
                }
            }
        }
    }
}

test "qword candidate all masks preserve integer and floating bit patterns" {
    try check(u64);
    try check(i64);
    try check(f64);
}

test "qword candidate comptime uses exact portable semantics" {
    if (comptime qword.supported(u64, 4)) {
        const D = Block(u64, .{ .fixed = 4 });
        const result = comptime blk: {
            var out: [4]u64 = @splat(99);
            const n = D.compressStoreAvx2(&out, D.Mask.fromBits(10), .{ 1, 2, 3, 4 });
            break :blk .{ n, out, @as([4]u64, D.compressAvx2(D.Mask.fromBits(10), .{ 1, 2, 3, 4 })) };
        };
        try std.testing.expectEqual(@as(usize, 2), result[0]);
        try std.testing.expectEqual([4]u64{ 2, 4, 99, 99 }, result[1]);
        try std.testing.expectEqual([4]u64{ 2, 4, 0, 0 }, result[2]);
    }
}

fn guard(comptime T: type) !void {
    const D = Block(T, .{ .fixed = 4 });
    const page = std.heap.pageSize();
    const linux = std.os.linux;
    const mapping = linux.mmap(null, page * 2, .{ .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    if (linux.errno(mapping) != .SUCCESS) return error.MmapFailed;
    const raw: [*]u8 = @ptrFromInt(mapping);
    defer _ = linux.munmap(raw, page * 2);
    try std.testing.expectEqual(@as(usize, 0), linux.mprotect(raw + page, page, .{}));
    const words = [4]u64{ 0x8000000000000000, 0x7ff0000000000001, 0xffffffffffffffff, 0x7ff800000000beef };
    for (0..16) |bits| {
        const count: usize = @popCount(@as(u4, @intCast(bits)));
        const dst: [*]T = @ptrCast(@alignCast(raw + page - count * 8));
        // A roomy slice crosses PROT_NONE. The operation must write only count
        // elements, including when count=0 but dst.len is nonzero.
        for ([_]usize{ count, count + 4 }) |capacity| {
            try std.testing.expectEqual(count, D.compressStoreAvx2(dst[0..capacity], D.Mask.fromBits(bits), @bitCast(words)));
            var rank: usize = 0;
            for (words, 0..) |word, lane| {
                if (bits & (@as(usize, 1) << @intCast(lane)) != 0) {
                    try std.testing.expectEqual(word, @as(u64, @bitCast(dst[rank])));
                    rank += 1;
                }
            }
        }
    }
}

test "qword candidate exact stores stop at inaccessible guard page" {
    if (comptime builtin.os.tag != .linux or !qword.supported(u64, 4)) return error.SkipZigTest;
    try guard(u64);
    try guard(i64);
    try guard(f64);
}
