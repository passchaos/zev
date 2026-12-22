const std = @import("std");
const zev = @import("zev");

const Pixels = zev.Block(u32, .{ .fixed = 8 });
const Bytes8 = zev.Block(u8, .{ .fixed = 8 });
const Bytes16 = zev.Block(u8, .{ .fixed = 16 });
const Bytes32 = @Vector(32, u8);

inline fn storeEight(words: Pixels.V, out: *[24]u8) void {
    // The high lane keeps its first four RGB bytes at the end so they can
    // replace one dword of the low lane. Its remaining eight begin at byte 0.
    const mask: Bytes32 = .{
        0, 1, 2, 4, 5,  6,  8,  9,  10,   12,   13,   14,   0x80, 0x80, 0x80, 0x80,
        5, 6, 8, 9, 10, 12, 13, 14, 0x80, 0x80, 0x80, 0x80, 0,    1,    2,    4,
    };
    const fragments: [2]@Vector(4, u32) = @bitCast(@extern(*const fn (Bytes32, Bytes32) callconv(.c) Bytes32, .{
        .name = "llvm.x86.avx2.pshuf.b",
    })(@bitCast(words), mask));
    const first = @shuffle(u32, fragments[0], fragments[1], [4]i32{ 0, 1, 2, ~@as(i32, 3) });
    const last = @shuffle(u32, fragments[1], undefined, [2]i32{ 0, 1 });
    Bytes16.store(out, @bitCast(first));
    Bytes8.store(out[16..], @bitCast(last));
}

/// The caller supplies all 256 packed RGB words, with absent entries black.
pub fn expand(indices: []const u8, words: *const [256]u32, out: []u8) void {
    std.debug.assert(out.len / 3 == indices.len and out.len % 3 == 0);
    var offset: usize = 0;
    while (indices.len - offset >= Pixels.N) : (offset += Pixels.N) {
        const index: @Vector(Pixels.N, u32) = @intCast(Bytes8.load(indices[offset..]));
        const colors = Pixels.gatherAvx2(words, index, Pixels.Mask.splat(true), 0);
        storeEight(colors, out[3 * offset ..][0..24]);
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
