const z = @import("zev");
const options = @import("negative_options");

export fn force() void {
    const D = z.Block(u32, .{ .fixed = 8 });
    switch (options.operation) {
        0 => _ = z.intrinsics.x86.shuffleBytes(@splat(1), @splat(0)),
        1 => _ = z.intrinsics.x86.mulHighU16(@splat(1), @splat(2)),
        2 => _ = z.intrinsics.x86.mulHighI16(@splat(1), @splat(2)),
        3 => _ = z.intrinsics.x86.averageU8(@splat(1), @splat(2)),
        4 => _ = z.intrinsics.x86.averageU16(@splat(1), @splat(2)),
        5 => _ = z.intrinsics.aarch64.tableLookup(@splat(1), @splat(0)),
        6 => _ = D.gatherAvx2(&.{}, @splat(0), D.Mask.splat(false), 0),
        else => unreachable,
    }
}
