const std = @import("std");

pub const Entry = *const fn ([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) callconv(.c) usize;
extern fn zev_hwy_means_static([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) callconv(.c) usize;
extern fn zev_hwy_means_dynamic([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) callconv(.c) usize;
extern fn zev_hwy_means_native([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) callconv(.c) usize;
extern fn zev_hwy_vector_g1([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) callconv(.c) usize;
extern fn zev_hwy_vector_g2([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) callconv(.c) usize;
extern fn zev_hwy_vector_g4([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) callconv(.c) usize;
extern fn zev_fs_means_static([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) callconv(.c) usize;
extern fn zev_fs_means_dynamic([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) callconv(.c) usize;
extern fn zev_fs_vector8([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) callconv(.c) usize;
extern fn zev_fs_prepare() callconv(.c) void;
extern fn zev_fs_vector_prepare() callconv(.c) void;

pub const names = [_][]const u8{ "highway_static", "highway_dynamic", "highway_native", "highway_vector_g1", "highway_vector_g2", "highway_vector_g4", "fearless_static", "fearless_dynamic", "fearless_vector8" };
pub const entries = [_]Entry{ zev_hwy_means_static, zev_hwy_means_dynamic, zev_hwy_means_native, zev_hwy_vector_g1, zev_hwy_vector_g2, zev_hwy_vector_g4, zev_fs_means_static, zev_fs_means_dynamic, zev_fs_vector8 };

pub fn prepare() void {
    zev_fs_prepare();
    zev_fs_vector_prepare();
}

pub fn reference(words: []const u16, tokens: []const u32, width: usize, out: []f32) usize {
    @setFloatMode(.strict);
    if (width == 0 or tokens.len == 0 or words.len % width != 0 or out.len < width) return 0;
    for (tokens) |id| if (id >= words.len / width) return 0;
    for (out[0..width], 0..) |*value, col| {
        var total: f64 = 0;
        for (tokens) |id| {
            const decoded: f32 = @bitCast(@as(u32, words[@as(usize, id) * width + col]) << 16);
            total += @as(f64, decoded);
        }
        const mean: f32 = @floatCast(total / @as(f64, @floatFromInt(tokens.len)));
        const bits: u32 = @bitCast(mean);
        value.* = @bitCast((bits +% 0x7fff +% ((bits >> 16) & 1)) & 0xffff0000);
    }
    return width;
}

pub fn check(entry: Entry, name: []const u8, words: []const u16, tokens: []const u32, width: usize, capacity: usize) !void {
    var expected: [67]f32 = @splat(7);
    var actual: [67]f32 = @splat(7);
    const result = reference(words, tokens, width, expected[1..][0..capacity]);
    try std.testing.expectEqual(result, entry(words.ptr, words.len, tokens.ptr, tokens.len, width, actual[1..].ptr, capacity));
    for (expected, actual, 0..) |a, b, i| {
        const want: u32 = @bitCast(a);
        const got: u32 = @bitCast(b);
        // IEEE arithmetic does not specify the NaN payload chosen when
        // several operands contribute. Cross-compiler comparisons require
        // NaN classification there, but single-token BF16 conversion remains
        // bit-exact (including every signaling NaN encoding).
        if (tokens.len > 1 and std.math.isNan(a) and std.math.isNan(b)) continue;
        if (want != got) {
            std.debug.print("{s}: width={d} tokens={d} lane={d} expected={x} actual={x}\n", .{ name, width, tokens.len, i, want, got });
            return error.IncorrectComparison;
        }
    }
}
