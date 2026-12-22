const z = @import("zev");
const D = z.Block(u16, .{ .fixed = 16 });

export fn zev_rgb16_one(noalias red: *const [16]u16, noalias green: *const [16]u16, noalias blue: *const [16]u16, noalias dst: *[48]u16) void {
    D.storeInterleaved(3, dst, .{ D.load(red), D.load(green), D.load(blue) });
}

export fn zev_rgb16_all(noalias red: [*]const u16, noalias green: [*]const u16, noalias blue: [*]const u16, noalias dst: [*]u16, blocks: usize) void {
    for (0..blocks) |i| {
        const input = i * D.N;
        const output = i * D.N * 3;
        D.storeInterleaved(3, dst[output..][0 .. D.N * 3], .{
            D.load(red[input..][0..D.N]),
            D.load(green[input..][0..D.N]),
            D.load(blue[input..][0..D.N]),
        });
    }
}
