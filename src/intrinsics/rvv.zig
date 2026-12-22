const std = @import("std");
const builtin = @import("builtin");

fn requireVector() void {
    if (comptime builtin.cpu.arch != .riscv64 or !std.Target.riscv.featureSetHas(builtin.cpu.features, .v))
        @compileError("zev RVV intrinsics require a riscv64 object compiled with v");
    if (comptime builtin.zig_backend != .stage2_llvm)
        @compileError("zev RVV intrinsics require the stock LLVM backend (-fllvm)");
}

/// Actual VLEN in bytes. Call only after establishing this thread's permission.
pub fn vectorBytes() usize {
    comptime requireVector();
    return asm volatile ("csrr %[bytes], vlenb"
        : [bytes] "=r" (-> usize),
    );
}

/// Count UTF-8 non-continuation bytes using each vsetvli's actual active lanes.
/// Ordinary scalar ABI; vl/vtype and vector registers are caller-clobbered.
pub fn countStarts(bytes: []const u8) usize {
    comptime requireVector();
    var offset: usize = 0;
    var total: usize = 0;
    while (offset < bytes.len) {
        var active: usize = undefined;
        var matches: usize = undefined;
        asm volatile (
            \\vsetvli %[active], %[remaining], e8, m1, ta, ma
            \\vle8.v v8, (%[source])
            \\vand.vx v8, v8, %[mask]
            \\vmsne.vx v0, v8, %[continuation]
            \\vcpop.m %[matches], v0
            : [active] "=&r" (active),
              [matches] "=&r" (matches),
            : [source] "r" (bytes.ptr + offset),
              [remaining] "r" (bytes.len - offset),
              [mask] "r" (@as(usize, 0xc0)),
              [continuation] "r" (@as(usize, 0x80)),
            : .{ .v0 = true, .v8 = true, .vl = true, .vtype = true, .memory = true });
        offset +%= active;
        total +%= matches;
    }
    return total;
}
