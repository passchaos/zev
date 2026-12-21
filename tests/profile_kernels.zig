const z = @import("zev");

pub fn countStarts(input: []const u8) usize {
    return z.countIf(u8, input, starts);
}

fn starts(comptime D: type, value: D.V) D.Mask {
    return D.ne(value & D.splat(0xc0), D.splat(0x80));
}

pub fn countBits(input: []const u64) u64 {
    const D = z.Block(u64, .native);
    var chunks = D.chunks(input.len);
    var result: u64 = 0;
    while (chunks.full()) |chunk| result += @reduce(.Add, D.popCount(chunk.load(input)));
    if (chunks.tail()) |tail| result += @reduce(.Add, D.popCount(tail.loadOr(input, 0)));
    return result;
}
