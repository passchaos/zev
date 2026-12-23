const std = @import("std");
const builtin = @import("builtin");
const blocks = @import("../block.zig");

pub const supported = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
    std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

// Same LLVM intrinsic convention as ops/count_x86.zig. No pointer or memory
// operand: Block.load owns the exact, unaligned-safe 32-byte read.
inline fn sumsOfEight(value: @Vector(32, u8)) @Vector(4, u64) {
    return @extern(*const fn (@Vector(32, u8), @Vector(32, u8)) callconv(.c) @Vector(4, u64), .{
        .name = "llvm.x86.avx2.psad.bw",
    })(value, @splat(0));
}

pub fn sum(comptime Acc: type, src: []const u8) Acc {
    comptime {
        if (!supported or (Acc != u32 and Acc != u64)) @compileError("unsupported byte wrapping sum");
    }
    const D = blocks.Block(u8, .{ .fixed = 32 });
    const Sums = @Vector(4, u64);
    var accumulators: [4]Sums = @splat(@splat(0));
    var offset: usize = 0;
    while (src.len - offset >= 4 * D.N) : (offset += 4 * D.N) {
        inline for (0..4) |i|
            accumulators[i] +%= sumsOfEight(D.load(src[offset + i * D.N ..]));
    }
    var combined = (accumulators[0] +% accumulators[1]) +% (accumulators[2] +% accumulators[3]);
    while (src.len - offset >= D.N) : (offset += D.N)
        combined +%= sumsOfEight(D.load(src[offset..]));
    // Integer reduction and lane additions are modulo 2^64. Truncating that
    // result to u32 is equivalent to reducing modulo 2^32 at every addition.
    var result: u64 = @reduce(.Add, combined);
    for (src[offset..]) |value| result +%= value;
    return @truncate(result);
}
