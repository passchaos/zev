const std = @import("std");
const builtin = @import("builtin");
const crc = @import("crc");
pub const panic = std.debug.simple_panic;

export fn zev_native_crc_batch(previous: u32, bytes: [*]const u8, len: usize, kind: u32, iterations: usize) usize {
    var result: usize = 0;
    for (0..iterations) |_| {
        std.mem.doNotOptimizeAway(bytes);
        if (kind == 0) {
            result += if (comptime builtin.cpu.arch == .x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .pclmul))
                (if (len >= crc.min_input_len) crc.ieeePclmul(previous, bytes[0..len]) else crc.ieee(previous, bytes[0..len]))
            else if (comptime builtin.cpu.arch == .aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .aes))
                (if (len >= crc.min_input_len) crc.ieeePmull(previous, bytes[0..len]) else crc.ieee(previous, bytes[0..len]))
            else
                crc.ieee(previous, bytes[0..len]);
        } else {
            result += nativeCastagnoli(previous, bytes[0..len]);
        }
    }
    return result;
}

inline fn nativeCastagnoli(previous: u32, bytes: []const u8) u32 {
    if (comptime builtin.cpu.arch == .x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .pclmul)) {
        if (bytes.len >= crc.min_input_len) return crc.castagnoliPclmul(previous, bytes);
    } else if (comptime builtin.cpu.arch == .aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .aes)) {
        if (bytes.len >= crc.min_input_len) return crc.castagnoliPmull(previous, bytes);
    }
    return if (comptime builtin.cpu.arch == .x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2))
        crc.castagnoliSse42(previous, bytes)
    else if (comptime builtin.cpu.arch == .aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .crc))
        crc.castagnoliArm(previous, bytes)
    else
        crc.castagnoli(previous, bytes);
}
