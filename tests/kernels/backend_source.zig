const builtin = @import("builtin");
const z = @import("zev");

pub fn backendTag() u32 {
    return @intFromEnum(builtin.zig_backend);
}

fn transform(input: []const u8, output: []u8, comptime direct: bool) usize {
    if (input.len != output.len) return 0;
    const D = z.Block(u8, .{ .fixed = 16 });
    const alphabet: D.V = "0123456789abcdef".*;
    var chunks = D.chunks(input.len);
    while (chunks.full()) |chunk| {
        const indices = chunk.load(input) & D.splat(15);
        const result = if (!direct) D.tableLookup(alphabet, indices) else if (comptime builtin.cpu.arch == .x86_64) z.intrinsics.x86.shuffleBytes(alphabet, indices) else z.intrinsics.aarch64.tableLookup(alphabet, indices);
        chunk.store(output, result);
    }
    if (chunks.tail()) |tail| {
        const indices = tail.loadOr(input, 0) & D.splat(15);
        const result = if (!direct) D.tableLookup(alphabet, indices) else if (comptime builtin.cpu.arch == .x86_64) z.intrinsics.x86.shuffleBytes(alphabet, indices) else z.intrinsics.aarch64.tableLookup(alphabet, indices);
        tail.store(output, result);
    }
    return input.len;
}

pub fn mapBytes(input: []const u8, output: []u8) usize {
    return transform(input, output, false);
}

pub fn mapBytesSpecialized(input: []const u8, output: []u8) usize {
    return transform(input, output, true);
}
