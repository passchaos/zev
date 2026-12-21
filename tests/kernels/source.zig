const z = @import("zev");
const builtin = @import("builtin");
const helper = @import("helper");
comptime {
    if (!helper.features.eql(builtin.cpu.features) or helper.width != z.Block(u8, .native).N)
        @compileError("kernel dependency was compiled for another target");
}

pub fn countStarts(bytes: []const u8) usize {
    return z.countIf(u8, bytes, starts);
}
fn starts(comptime D: type, x: D.V) D.Mask {
    return D.ne(x & D.splat(0xc0), D.splat(0x80));
}
pub fn satAdd(a: []const u8, b: []const u8, out: []u8) usize {
    const D = z.Block(u8, .native);
    const n = @min(a.len, b.len, out.len);
    var chunks = D.chunks(n);
    while (chunks.full()) |c| c.store(out, c.load(a) +| c.load(b));
    if (chunks.tail()) |t| t.store(out, t.loadOr(a, 0) +| t.loadOr(b, 0));
    return n;
}
pub fn empty() usize {
    return 42;
}
pub fn fill(out: []u16, value: u16) void {
    @memset(out, value);
}
pub fn size(value: usize) isize {
    return @intCast(value);
}
pub fn copyNoAlias(noalias src: []const u8, noalias out: []u8) usize {
    const n = @min(src.len, out.len);
    @memcpy(out[0..n], src[0..n]);
    return n;
}
pub fn restrictedCount(bytes: []const u8) usize {
    return countStarts(bytes);
}
pub fn restrictedCountSpecialized(bytes: []const u8) usize {
    // The specialized algorithm intentionally requires a complete 128-byte prefix.
    return countStarts(bytes[0..128]) + countStarts(bytes[128..]);
}
pub fn auxiliary(comptime T: type, value: T) T {
    return value;
}
