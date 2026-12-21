const std = @import("std");
const builtin = @import("builtin");

/// Exact unsigned sum of sixteen bytes (0..4080). UADDLV followed by a scalar
/// register transfer; requires baseline NEON, with no wrapping or saturation.
pub inline fn sumU8(value: @Vector(16, u8)) u16 {
    if (comptime builtin.cpu.arch != .aarch64 or !std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon))
        @compileError("zev byte sum requires an aarch64 object compiled with neon");
    const result = asm ("uaddlv h0, %[value].16b"
        : [result] "={v0}" (-> @Vector(8, u16)),
        : [value] "w" (value),
    );
    return result[0];
}

fn requireDot() void {
    if (comptime builtin.cpu.arch != .aarch64 or !std.Target.aarch64.featureSetHas(builtin.cpu.features, .dotprod))
        @compileError("zev dot product requires an aarch64 object compiled with dotprod");
}

/// One UDOT. Each group of four byte products is added to its u32 accumulator,
/// with wrapping integer semantics.
pub inline fn dotU8(acc: @Vector(4, u32), a: @Vector(16, u8), b: @Vector(16, u8)) @Vector(4, u32) {
    requireDot();
    var result = acc;
    asm ("udot %[acc].4s, %[a].16b, %[b].16b"
        : [acc] "+w" (result),
        : [a] "w" (a),
          [b] "w" (b),
    );
    return result;
}

/// One SDOT, grouping four signed byte products per i32 accumulator, wrapping.
pub inline fn dotI8(acc: @Vector(4, i32), a: @Vector(16, i8), b: @Vector(16, i8)) @Vector(4, i32) {
    requireDot();
    var result = acc;
    asm ("sdot %[acc].4s, %[a].16b, %[b].16b"
        : [acc] "+w" (result),
        : [a] "w" (a),
          [b] "w" (b),
    );
    return result;
}
