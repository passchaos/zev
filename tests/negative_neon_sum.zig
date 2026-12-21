const z = @import("zev");
export fn unavailable() u16 {
    return z.intrinsics.aarch64.sumU8(@splat(1));
}
