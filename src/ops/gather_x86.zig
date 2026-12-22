const std = @import("std");
const builtin = @import("builtin");

pub inline fn gatherAvx2(
    comptime T: type,
    comptime lanes: usize,
    src: []const T,
    indices: @Vector(lanes, u32),
    active: @Vector(lanes, bool),
    fill: T,
) @Vector(lanes, T) {
    comptime {
        if (T != u32 and T != i32 and T != f32)
            @compileError("gatherAvx2 requires u32, i32, or f32 elements");
        if (lanes != 4 and lanes != 8)
            @compileError("gatherAvx2 requires four or eight lanes");
        if (builtin.cpu.arch != .x86_64 or !std.Target.x86.featureSetHas(builtin.cpu.features, .avx2))
            @compileError("gatherAvx2 requires an x86_64 target compiled with AVX2");
        if (builtin.zig_backend != .stage2_llvm)
            @compileError("gatherAvx2 requires Zig's LLVM backend (-fllvm)");
    }
    if (@inComptime()) @compileError("gatherAvx2 requires runtime evaluation");

    const V = @Vector(lanes, u32);
    // VPGATHERDD sign-extends the offsets before scaling them by four.
    const limit: u32 = @intCast(@min(src.len, @as(usize, 1 << 31)));
    std.debug.assert(@reduce(.And, !active | (indices < @as(V, @splat(limit)))));

    const mask = @select(u32, active, @as(V, @splat(std.math.maxInt(u32))), @as(V, @splat(0)));
    const passthrough: V = @splat(@bitCast(fill));
    const gather = @extern(*const fn (V, [*]const u8, V, V, u8) callconv(.c) V, .{
        .name = if (lanes == 4) "llvm.x86.avx2.gather.d.d" else "llvm.x86.avx2.gather.d.d.256",
    });
    return @bitCast(gather(passthrough, @ptrCast(src.ptr), indices, mask, 4));
}
