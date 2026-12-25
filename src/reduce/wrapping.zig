const blocks = @import("../block.zig");
const x86 = @import("wrapping_x86.zig");

/// Same-width modular integer sum. On x86-64 (SSE2 / AVX2), dispatches all
/// lengths through `wrapping_x86`; other targets use the portable 4-way vector
/// path when at least one native vector is available.
pub inline fn sum(comptime T: type, src: []const T) T {
    if (comptime x86.supported) return x86.sum(T, src);
    const D = blocks.Block(T, .native);
    if (comptime D.N > 1) {
        if (src.len >= D.N) return sumPortable(T, src);
    }
    var result: T = 0;
    for (src) |value| result +%= value;
    return result;
}

fn sumPortable(comptime T: type, src: []const T) T {
    const D = blocks.Block(T, .native);
    const ways = 4;
    var accumulators: [ways]D.V = undefined;
    inline for (0..ways) |i| accumulators[i] = @splat(0);
    var offset: usize = 0;
    while (src.len - offset >= ways * D.N) : (offset += ways * D.N) {
        inline for (0..ways) |i| accumulators[i] +%= D.load(src[offset + i * D.N ..]);
    }
    var combined = (accumulators[0] +% accumulators[1]) +% (accumulators[2] +% accumulators[3]);
    while (src.len - offset >= D.N) : (offset += D.N) combined +%= D.load(src[offset..]);
    // Integer @reduce(.Add) wraps even in safe modes. Vector accumulation must
    // explicitly use +% too, rather than ordinary checked vector addition.
    var result: T = @reduce(.Add, combined);
    for (src[offset..]) |value| result +%= value;
    return result;
}
