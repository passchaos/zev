const ByteBlock = @Vector(16, u8);

// Calling the intrinsic directly lets LLVM choose consecutive registers
// without imposing a fixed register group on the caller.
inline fn select(comptime count: usize, table: [count]ByteBlock, indices: ByteBlock) ByteBlock {
    return switch (count) {
        2 => @extern(*const fn (ByteBlock, ByteBlock, ByteBlock) callconv(.c) ByteBlock, .{
            .name = "llvm.aarch64.neon.tbl2.v16i8",
        })(table[0], table[1], indices),
        4 => @extern(*const fn (ByteBlock, ByteBlock, ByteBlock, ByteBlock, ByteBlock) callconv(.c) ByteBlock, .{
            .name = "llvm.aarch64.neon.tbl4.v16i8",
        })(table[0], table[1], table[2], table[3], indices),
        else => unreachable,
    };
}

inline fn parts(comptime n: usize, bytes: @Vector(n, u8)) [n / 16]ByteBlock {
    var result: [n / 16]ByteBlock = undefined;
    inline for (&result, 0..) |*block, i| {
        const lanes: @Vector(16, i32) = comptime blk: {
            var mask: [16]i32 = undefined;
            for (&mask, 0..) |*lane, j| lane.* = @intCast(i * 16 + j);
            break :blk mask;
        };
        block.* = @shuffle(u8, bytes, undefined, lanes);
    }
    return result;
}

inline fn lookupBlocks(comptime n: usize, comptime count: usize, blocks: [count]ByteBlock, indices: @Vector(n, u8)) @Vector(n, u8) {
    const offsets = parts(n, indices);
    var result: [n / 16]ByteBlock = undefined;
    inline for (&result, offsets) |*value, offset| value.* = select(count, blocks, offset);
    return @bitCast(result);
}

pub inline fn lookup(comptime n: usize, table: @Vector(n, u8), indices: @Vector(n, u8)) @Vector(n, u8) {
    return lookupBlocks(n, n / 16, parts(n, table), indices);
}

pub inline fn lookup2(comptime n: usize, a: @Vector(n, u8), b: @Vector(n, u8), indices: @Vector(n, u8)) @Vector(n, u8) {
    return lookupBlocks(n, n / 8, parts(n, a) ++ parts(n, b), indices);
}
