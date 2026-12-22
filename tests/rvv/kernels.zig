const std = @import("std");
const z = @import("zev");

extern fn zev_rvv_panic(bytes: [*]const u8, len: usize) noreturn;
extern fn zev_rvv_observe() void;
pub const panic = std.debug.FullPanic(forwardPanic);
fn forwardPanic(message: []const u8, _: ?usize) noreturn {
    zev_rvv_panic(message.ptr, message.len);
}

export fn zev_rvv_count_starts(bytes: [*]const u8, len: usize) usize {
    zev_rvv_observe();
    return z.intrinsics.rvv.countStarts(bytes[0..len]);
}

export fn zev_rvv_vector_bytes() usize {
    return z.intrinsics.rvv.vectorBytes();
}
