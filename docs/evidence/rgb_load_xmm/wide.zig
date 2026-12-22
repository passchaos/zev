const z = @import("zev");

inline fn load(comptime T: type, src: *const [96 / @sizeOf(T)]T, r: *[32 / @sizeOf(T)]T, g: *[32 / @sizeOf(T)]T, b: *[32 / @sizeOf(T)]T) void {
    const D = z.Block(T, .{ .fixed = 32 / @sizeOf(T) });
    const planes = D.loadInterleaved(3, src);
    D.store(r, planes[0]);
    D.store(g, planes[1]);
    D.store(b, planes[2]);
}

export fn rgb8x32(src: *const [96]u8, r: *[32]u8, g: *[32]u8, b: *[32]u8) void {
    load(u8, src, r, g, b);
}

export fn rgb16x16(src: *const [48]u16, r: *[16]u16, g: *[16]u16, b: *[16]u16) void {
    load(u16, src, r, g, b);
}
