const std = @import("std");
const builtin = @import("builtin");
const one = @import("one");
const experiment = @import("experiment");
const fixture = @import("fixture");

const Guard = struct {
    mapping: []align(std.heap.page_size_min) u8,
    bytes: []u8,
    fn init(length: usize) !Guard {
        const page = std.heap.pageSize();
        const pages = (length + page - 1) / page;
        const mapping = try std.posix.mmap(null, (pages + 2) * page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
        errdefer std.posix.munmap(mapping);
        if (std.c.mprotect(@ptrCast(@alignCast(mapping.ptr + page)), pages * page, .{ .READ = true, .WRITE = true }) != 0) return error.ProtectFailed;
        return .{ .mapping = mapping, .bytes = mapping[page + pages * page - length ..][0..length] };
    }
    fn deinit(self: Guard) void {
        std.posix.munmap(self.mapping);
    }
};

test "real Huffman streams tree and output stop at inaccessible pages" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const single = try one.resolve(std.testing.io, .{ .pick = .available });
    const available = try experiment.resolve(std.testing.io, .{ .pick = .available });
    for ([_]bool{ false, true }) |wide| for ([_]usize{ 6, 7, 8, 9, 63, 64, 65, 127, 128, 129, 4096 }) |length| {
        const input = try fixture.make(std.testing.allocator, length, wide);
        defer input.deinit(std.testing.allocator);
        const tree = try Guard.init(input.weights.len);
        defer tree.deinit();
        const streams = try Guard.init(input.streams.len);
        defer streams.deinit();
        const output = try Guard.init(length);
        defer output.deinit();
        @memcpy(tree.bytes, input.weights);
        @memcpy(streams.bytes, input.streams);
        try std.testing.expectEqual(length, single.huffman(tree.bytes, streams.bytes, &input.lengths, output.bytes));
        try std.testing.expectEqualSlices(u8, input.expected, output.bytes);
        try std.testing.expectEqual(length, available.huffman(tree.bytes, streams.bytes, &input.lengths, output.bytes));
        try std.testing.expectEqualSlices(u8, input.expected, output.bytes);
    };
}
