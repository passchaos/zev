const std = @import("std");
const plain = @import("plain");
const pointer = @import("pointer");
const length = @import("length");

export fn zev_hot_direct(value: u64) u64 {
    return plain.direct.valueTag(value);
}

export fn zev_hot_pointer(plan: *const pointer.Plan, value: u64) u64 {
    return plan.valueTag(value);
}

export fn zev_hot_length(plan: *const length.Plan, bytes: [*]const u8, count: usize) usize {
    return plan.lengthTag(bytes[0..count]);
}

const PointerRoutes = @FieldType(pointer.Plan, "route_0");
const LengthRoutes = @FieldType(length.Plan, "route_0");
const layout = [_]usize{
    1,                                                                        @sizeOf(usize),
    @offsetOf(pointer.Plan, "route_0") + @offsetOf(PointerRoutes, "entries"), @offsetOf(length.Plan, "route_0") + @offsetOf(LengthRoutes, "entries"),
    @typeInfo(@FieldType(LengthRoutes, "entries")).array.len,
};
comptime {
    @export(&layout, .{ .name = "zev_hot_layout" });
}

pub fn main(init: std.process.Init) !void {
    const p = try pointer.resolve(init.io, .{ .pick = .available });
    const available = try length.resolve(init.io, .{ .pick = .available });
    const planned = try length.resolve(init.io, .{});
    var state: u64 = 0x123456789abcdef0;
    for (0..256) |_| {
        state = state *% 6364136223846793005 +% 1;
        const expected = state ^ 0x123456789abcdef0;
        if (@call(.never_inline, zev_hot_direct, .{state}) != expected or @call(.never_inline, zev_hot_pointer, .{ &p, state }) != expected) return error.IncorrectValue;
    }
    var bytes: [8193]u8 = @splat(0);
    for ([_]usize{ 0, 7, 8, 9, 15, 16, 17, 31, 32, 33, 63, 64, 65, 127, 128, 129, 511, 512, 513, 4095, 4096, 4097, 8193 }) |n| {
        const expected = n ^ 0xa55a;
        if (@call(.never_inline, zev_hot_length, .{ &available, bytes[0..].ptr, n }) != expected or @call(.never_inline, zev_hot_length, .{ &planned, bytes[0..].ptr, n }) != expected) return error.IncorrectLength;
    }
    const retained_layout: *const volatile [5]usize = @ptrCast(@extern(*const [5]usize, .{ .name = "zev_hot_layout" }));
    std.debug.print("hotpath pointer={s} length={s} boundaries={d} inputs=558 id={s}\n", .{ @tagName(p.explain(.valueTag, 0).selected), @tagName(planned.explain(.lengthTag, 8193).selected), retained_layout[4], pointer.build_id });
    std.debug.print("hotpath direct_id={s} length_id={s}\n", .{ plain.build_id, length.build_id });
}
