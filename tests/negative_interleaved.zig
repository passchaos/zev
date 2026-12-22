const z = @import("zev");
const options = @import("negative_options");

export fn force() void {
    const D = z.Block(u8, .{ .fixed = 16 });
    var input: [128]u8 = @splat(1);
    switch (options.operation) {
        0 => _ = z.intrinsics.aarch64.loadInterleaved128(u8, 4, &input),
        1 => z.intrinsics.aarch64.storeInterleaved64(u8, 4, &input, @splat(@splat(1))),
        2 => _ = z.intrinsics.aarch64.loadInterleaved128(u8, 8, &input),
        3 => {
            var words: [2]u64 = @splat(1);
            _ = z.intrinsics.aarch64.loadInterleaved64(u64, 2, &words);
        },
        4 => _ = D.loadInterleaved(5, &input),
        else => unreachable,
    }
}
