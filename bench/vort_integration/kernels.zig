const builtin = @import("builtin");
const crc = @import("crc");

pub fn ieee(previous: u32, bytes: []const u8) u32 {
    return switch (builtin.cpu.arch) {
        .aarch64 => crc.ieeePmull(previous, bytes),
        .x86_64 => crc.ieeePclmul(previous, bytes),
        else => @compileError("Vort format CRC integration requires aarch64 or x86_64"),
    };
}

pub fn castagnoli(previous: u32, bytes: []const u8) u32 {
    return switch (builtin.cpu.arch) {
        .aarch64 => crc.castagnoliPmull(previous, bytes),
        .x86_64 => crc.castagnoliPclmul(previous, bytes),
        else => @compileError("Vort format CRC integration requires aarch64 or x86_64"),
    };
}
