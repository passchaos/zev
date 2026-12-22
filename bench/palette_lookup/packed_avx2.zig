const std = @import("std");
const zev = @import("zev");

const Pixels = zev.Block(u32, .{ .fixed = 8 });
const Bytes8 = zev.Block(u8, .{ .fixed = 8 });

/// The caller supplies all 256 packed RGB words, with absent entries black.
pub fn expand(indices: []const u8, words: *const [256]u32, out: []u8) void {
    std.debug.assert(out.len / 3 == indices.len and out.len % 3 == 0);
    var offset: usize = 0;
    while (indices.len - offset >= Pixels.N) : (offset += Pixels.N) {
        const index: @Vector(Pixels.N, u32) = @intCast(Bytes8.load(indices[offset..]));
        const colors = Pixels.gatherAvx2(words, index, Pixels.Mask.splat(true), 0);
        Pixels.storeU24Le(out[3 * offset ..][0..24], colors);
    }
    for (indices[offset..], offset..) |index, i| {
        const color = words[index];
        std.mem.writeInt(u16, out[3 * i ..][0..2], @truncate(color), .little);
        out[3 * i + 2] = @truncate(color >> 16);
    }
}

test "packed RGB8 reads and writes exact lengths at protected pages" {
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 4, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const input = mapping[0..page];
    const output = mapping[page * 2 ..][0..page];
    for ([_][]u8{ input, output }) |mem| {
        try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(mem.ptr)), page, .{ .READ = true, .WRITE = true }));
    }
    var words: [256]u32 = undefined;
    for (&words, 0..) |*word, i| word.* = @as(u32, @intCast(i)) *% 0x0311_1d2f;
    @memset(words[200..], 0);
    for (0..66) |len| {
        const indices = input[page - len ..];
        const out = output[page - 3 * len ..];
        const sentinel = &output[page - 3 * len - 1];
        for (0..256) |start| {
            sentinel.* = 0xa5;
            for (indices, 0..) |*index, i| index.* = @truncate(start + i * 17);
            expand(indices, &words, out);
            try std.testing.expectEqual(@as(u8, 0xa5), sentinel.*);
            for (indices, 0..) |index, i| {
                inline for (0..3) |c| {
                    const expected: u8 = @truncate(words[index] >> (8 * c));
                    try std.testing.expectEqual(expected, out[3 * i + c]);
                }
            }
        }
    }
}
