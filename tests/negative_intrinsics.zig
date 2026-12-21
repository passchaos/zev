const z = @import("zev");
const builtin = @import("builtin");

export fn force() void {
    if (comptime builtin.cpu.arch == .x86_64) {
        _ = z.intrinsics.x86.carrylessMul(@splat(1), @splat(2), 0, 0);
    } else {
        _ = z.intrinsics.aarch64.dotU8(@splat(0), @splat(1), @splat(2));
    }
}
