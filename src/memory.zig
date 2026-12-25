const std = @import("std");

pub fn disjoint(comptime T: type, a: []const T, b: []const T) bool {
    if (a.len == 0 or b.len == 0) return true;
    if (@inComptime()) {
        // Comptime addresses have no integer representation. Two ranges
        // overlap if either first element occurs in the other range.
        for (a) |*element| if (element == &b[0]) return false;
        for (b) |*element| if (element == &a[0]) return false;
        return true;
    }
    const ap = @intFromPtr(a.ptr);
    const bp = @intFromPtr(b.ptr);
    return if (ap <= bp) bp - ap >= a.len * @sizeOf(T) else ap - bp >= b.len * @sizeOf(T);
}

pub fn assertTransformAlias(comptime T: type, input: []const T, output: []T) void {
    if (@inComptime() or std.debug.runtime_safety) {
        std.debug.assert((input.ptr == output.ptr and input.len == output.len) or disjoint(T, input, output));
    }
}
