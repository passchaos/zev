const z = @import("zev");
const options = @import("negative_options");

export fn force() void {
    const F = z.Block(f32, .{ .fixed = 4 });
    const I = z.Block(i32, .{ .fixed = 4 });
    const B = z.Block(u8, .{ .fixed = 4 });
    const Small = z.Block(u32, .{ .fixed = 2 });
    switch (options.operation) {
        0 => _ = F.tableLookup(@splat(1), @splat(0)),
        1 => _ = F.mulHigh(@splat(1), @splat(2)),
        2 => _ = F.averageFloor(@splat(1), @splat(2)),
        3 => _ = I.roundTiesEven(@splat(1)),
        4 => _ = F.intToFloat(f32, @splat(1)),
        5 => _ = I.intToFloat(i32, @splat(1)),
        6 => _ = F.floatToIntSat(f32, @splat(1)),
        7 => _ = I.compressStoreNeon(&.{}, I.Mask.splat(false), @splat(1)),
        8 => _ = B.gatherAvx2(&.{}, @splat(0), B.Mask.splat(false), 0),
        9 => _ = Small.gatherAvx2(&.{}, @splat(0), Small.Mask.splat(false), 0),
        else => unreachable,
    }
}
