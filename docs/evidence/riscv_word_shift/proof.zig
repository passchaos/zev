const z = @import("zev");

export fn vectorWord(value: u32) u32 {
    const D = z.Block(u32, .{ .fixed = 1 });
    return D.shiftRight(@splat(value), 1)[0];
}

export fn scalarWord(value: u32) u32 {
    return value >> 1;
}

export fn alignedWord(value: u32) u32 {
    const wide: @Vector(1, u64) = @intCast(@as(@Vector(1, u32), @splat(value)));
    const aligned = wide << @as(@Vector(1, u6), @splat(32));
    const shifted = aligned >> @as(@Vector(1, u6), @splat(33));
    const result: @Vector(1, u32) = @truncate(shifted);
    return result[0];
}

export fn signedWord(value: i32) i32 {
    const D = z.Block(i32, .{ .fixed = 1 });
    return D.shiftRight(@splat(value), 1)[0];
}

export fn wordFloor(a: u32, b: u32) u32 {
    const D = z.Block(u32, .{ .fixed = 1 });
    return D.averageFloor(@splat(a), @splat(b))[0];
}

export fn words(value: *const [4]u32, output: *[4]u32) void {
    const D = z.Block(u32, .{ .fixed = 4 });
    output.* = D.shiftRight(value.*, 1);
}
