const z = @import("zev");
const config = @import("negative_config");

comptime {
    switch (config.case) {
        0 => {
            _ = z.Block(bool, .native);
        },
        1 => {
            _ = z.Block(u8, .{ .cap = 0 });
        },
        2 => {
            _ = z.Block(u8, .{ .fixed = 3 });
        },
        3 => {
            _ = z.Block(u8, .{ .fixed = 128 });
        },
        4 => {
            _ = z.Block(u8, .{ .fixed = 1 }).repartition(u64);
        },
        5 => {
            const A = z.Block(u8, .{ .fixed = 4 });
            const B = z.Block(u16, .{ .fixed = 4 });
            const mask: A.Mask = B.Mask.splat(true);
            _ = mask;
        },
        6 => {
            _ = z.sumOrdered(u8, &.{1});
        },
        7 => {
            _ = z.Block(u8, .{ .fixed = 4 }).shuffle(@splat(1), .{ 0, 1, 2, 4 });
        },
        8 => {
            _ = z.Block(i16, .{ .fixed = 1 }).mulAddPairs(@splat(1), @splat(2));
        },
        9 => {
            // Wrapping applies to addition, not the input conversion to Acc.
            _ = z.sumTreeAs(u16, u8, &.{256}, .wrapping);
        },
        10 => {
            // Reaching max must not skip a later out-of-range conversion.
            _ = z.sumTreeAs(u16, u8, &.{ 255, 0, 0, 256 }, .saturating);
        },
        11 => {
            // Saturation must not hide a negative input after reaching max.
            _ = z.sumTreeAs(i16, u8, &.{ 255, 0, 0, -1 }, .saturating);
        },
        12 => {
            // Signed input widening into unsigned Acc must still reject negative elements.
            _ = z.sumOrderedAs(i8, u32, &.{ 127, 0, 0, -1 }, .saturating);
        },
        else => @compileError("unknown negative test"),
    }
}
