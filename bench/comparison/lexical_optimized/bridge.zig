const lexical = @import("lexical");
const prefix = @import("label").prefix;

fn ordinary(w: [*]const u16, wn: usize, t: [*]const u32, tn: usize, width: usize, out: [*]f32, on: usize) callconv(.c) usize {
    return lexical.lexicalMeans(w[0..wn], t[0..tn], width, out[0..on]);
}
fn fixed8(w: [*]const u16, wn: usize, t: [*]const u32, tn: usize, width: usize, out: [*]f32, on: usize) callconv(.c) usize {
    return lexical.fixed8(w[0..wn], t[0..tn], width, out[0..on]);
}
comptime {
    @export(&ordinary, .{ .name = prefix ++ "_ordinary" });
    @export(&fixed8, .{ .name = prefix ++ "_fixed8" });
}
