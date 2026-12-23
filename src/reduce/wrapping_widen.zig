const blocks = @import("../block.zig");

// u16 -> u32/u64 only: every input cast is representable, so modular addition
// may be reassociated without losing a conversion trap. Other contracts stay
// in the public scalar implementation. Called for a full native input block.
pub fn sum(comptime T: type, comptime Acc: type, src: []const T) Acc {
    comptime {
        if (T != u16 or (Acc != u32 and Acc != u64)) @compileError("unsupported wrapping widening");
    }
    const D = blocks.Block(Acc, .native);
    const Input = blocks.Block(T, .{ .fixed = D.N });
    const ways = 4;
    var accumulators: [ways]D.V = undefined;
    inline for (0..ways) |i| accumulators[i] = @splat(0);
    var offset: usize = 0;
    while (src.len - offset >= ways * D.N) : (offset += ways * D.N) {
        inline for (0..ways) |i| accumulators[i] +%= @as(D.V, @intCast(Input.load(src[offset + i * D.N ..])));
    }
    var combined = accumulators[0];
    inline for (1..ways) |i| combined +%= accumulators[i];
    while (src.len - offset >= D.N) : (offset += D.N)
        combined +%= @as(D.V, @intCast(Input.load(src[offset..])));
    // Integer reduction is modular even with runtime safety enabled.
    var result: Acc = @reduce(.Add, combined);
    for (src[offset..]) |value| result +%= @intCast(value);
    return result;
}
