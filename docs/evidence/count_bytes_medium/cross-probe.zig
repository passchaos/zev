const z = @import("zev");
fn starts(comptime D: type, x: D.V) D.Mask {
    return D.ne(x & D.splat(0xc0), D.splat(0x80));
}
export fn count_bytes(p: [*]const u8, n: usize) usize {
    return z.countIf(u8, p[0..n], starts);
}
