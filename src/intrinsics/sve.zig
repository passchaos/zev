const std = @import("std");
const builtin = @import("builtin");

/// Count non-continuation bytes using the executing thread's active SVE lanes.
/// No guessed VL, padding, fixed-size scalable vector value or scalar tail.
pub fn countStarts(bytes: []const u8) usize {
    if (comptime builtin.cpu.arch != .aarch64 or !std.Target.aarch64.featureSetHas(builtin.cpu.features, .sve))
        @compileError("zev SVE byte count requires an aarch64 object compiled with sve");
    if (comptime builtin.zig_backend != .stage2_llvm)
        @compileError("zev SVE byte count requires the stock LLVM backend (-fllvm)");
    var offset: usize = 0;
    var count: usize = 0;
    while (offset < bytes.len) {
        var active: usize = undefined;
        var matches: usize = undefined;
        asm volatile (
            \\whilelo p0.b, %[offset], %[limit]
            \\ld1b {z0.b}, p0/z, [%[source]]
            \\and z0.b, z0.b, #0xc0
            \\mov z1.b, #0x80
            \\cmpne p1.b, p0/z, z0.b, z1.b
            \\cntp %[matches], p0, p1.b
            \\cntp %[active], p0, p0.b
            : [active] "=&r" (active),
              [matches] "=&r" (matches),
            : [offset] "r" (offset),
              [limit] "r" (bytes.len),
              [source] "r" (bytes.ptr + offset),
            : .{ .z0 = true, .z1 = true, .p0 = true, .p1 = true, .nzcv = true, .memory = true });
        // Predicate counts are bounded by the remaining input length.
        offset +%= active;
        count +%= matches;
    }
    return count;
}
