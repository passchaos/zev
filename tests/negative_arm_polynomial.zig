const z = @import("zev");
const options = @import("negative_options");
export fn rejected() u32 {
    if (comptime options.pmull) return @truncate(@as(u128, @bitCast(z.intrinsics.aarch64.carrylessMul(.{ 1, 0 }, .{ 2, 0 }, 0, 0))));
    return z.intrinsics.aarch64.crc32CWord(0, 1);
}
