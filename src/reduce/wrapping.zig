const blocks = @import("../block.zig");

// Equal input/accumulator types and at least one full native vector. Modular
// integer addition permits independent lanes and arbitrary association. Other
// conversion and arithmetic contracts stay in the public scalar implementation.
pub fn sum(comptime T: type, src: []const T) T {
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
