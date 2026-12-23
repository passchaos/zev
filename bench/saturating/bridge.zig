const old = @import("old");
const candidate = @import("candidate");

export fn old_u8(p: [*]const u8, n: usize) u8 {
    return old.sumTreeAs(u8, u8, p[0..n], .saturating);
}
export fn new_u8(p: [*]const u8, n: usize) u8 {
    return candidate.sumTreeAs(u8, u8, p[0..n], .saturating);
}
export fn old_u16(p: [*]const u16, n: usize) u16 {
    return old.sumTreeAs(u16, u16, p[0..n], .saturating);
}
export fn new_u16(p: [*]const u16, n: usize) u16 {
    return candidate.sumTreeAs(u16, u16, p[0..n], .saturating);
}
