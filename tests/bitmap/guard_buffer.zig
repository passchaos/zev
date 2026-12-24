const std = @import("std");

pub const Edge = enum { first, last };

/// A page-rounded writable region between two inaccessible pages. Callers skip
/// non-Linux/macOS targets before instantiating this protected-page fixture.
/// Only `live` is readable; slices into either guard are always zero length.
pub fn Buffer(comptime T: type) type {
    return struct {
        const Self = @This();

        mapping: []align(std.heap.page_size_min) u8,
        live: []T,

        pub fn init(minimum_elements: usize) !Self {
            const page = std.heap.pageSize();
            std.debug.assert(page % @sizeOf(T) == 0);
            std.debug.assert(page % @alignOf(T) == 0);
            const live_bytes = std.mem.alignForward(usize, @max(minimum_elements, 1) * @sizeOf(T), page);
            const mapping = try std.posix.mmap(null, live_bytes + 2 * page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
            errdefer std.posix.munmap(mapping);
            const middle = mapping[page..][0..live_bytes];
            // This cast is on a page boundary, never on a placed slice's start.
            try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(middle.ptr)), live_bytes, .{ .READ = true, .WRITE = true }));
            const live: []T = @ptrCast(@alignCast(middle));
            return .{ .mapping = mapping, .live = live };
        }

        pub fn deinit(self: Self) void {
            std.posix.munmap(self.mapping);
        }

        /// An exact, element-aligned slice abutting the selected guard page.
        pub fn slice(self: Self, edge: Edge, len: usize) []T {
            std.debug.assert(len <= self.live.len);
            return switch (edge) {
                .first => self.live[0..len],
                .last => self.live[self.live.len - len ..],
            };
        }

        /// The entire writable side not covered by `slice(edge, len)`.
        pub fn uncovered(self: Self, edge: Edge, len: usize) []T {
            std.debug.assert(len <= self.live.len);
            return switch (edge) {
                .first => self.live[len..],
                .last => self.live[0 .. self.live.len - len],
            };
        }

        /// Unlike an empty prefix of `live`, this pointer itself is inaccessible.
        /// At the first edge use the guard's last T-sized cell; at the last edge
        /// use the following guard's first cell. Both addresses are T-aligned.
        pub fn emptyProtected(self: Self, edge: Edge) []T {
            const page = std.heap.pageSize();
            const start = switch (edge) {
                .first => page - @sizeOf(T),
                .last => page + self.live.len * @sizeOf(T),
            };
            const empty = self.mapping[start..][0..0];
            return @ptrCast(@alignCast(empty));
        }
    };
}
