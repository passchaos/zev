// Copied unchanged beside each isolated src/ snapshot by build.py.
const std = @import("std");
const zev = @import("src/root.zig");
const Window = @import("src/bitmap_window.zig").Window;
const prefix = @import("label.zig").prefix;

// Both APIs deliberately use the same scalar C ABI. Unused population arguments
// stay in the ABI so all slots pass through one C++ indirect-call timing loop.
fn population(
    bitmap: [*]const u8,
    bitmap_len: usize,
    bit_offset: usize,
    n: usize,
    _: [*]const u32,
    _: [*]u32,
    _: usize,
) callconv(.c) usize {
    @setFloatMode(.strict);
    // The fixed driver matrix supplies a valid, already sliced window. Do not
    // include Window.checked's public bounds checks in the internal-only API.
    const window: Window = .{
        .bytes = bitmap[0..bitmap_len],
        .start = @truncate(bit_offset),
        .end = @truncate(bit_offset + n),
    };
    return window.population();
}

fn compress(
    bitmap: [*]const u8,
    bitmap_len: usize,
    bit_offset: usize,
    n: usize,
    src: [*]const u32,
    dst: [*]u32,
    dst_len: usize,
) callconv(.c) usize {
    @setFloatMode(.strict);
    return zev.compressBitmapInto(u32, src[0..n], bitmap[0..bitmap_len], bit_offset, dst[0..dst_len]) catch
        std.math.maxInt(usize);
}

comptime {
    @export(&population, .{ .name = prefix ++ "_population" });
    @export(&compress, .{ .name = prefix ++ "_compress_u32" });
}
