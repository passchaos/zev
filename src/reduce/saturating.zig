const std = @import("std");
const blocks = @import("../block.zig");

// Runtime same-type u8/u16 only. Unsigned saturation is associative; inputs
// needing a conversion must retain the caller's per-element @intCast checks.
pub fn sum(comptime T: type, src: []const T) T {
    comptime std.debug.assert(T == u8 or T == u16);
    const D = blocks.Block(T, .native);
    const ways = 4;
    var accumulators: [ways]D.V = undefined;
    inline for (0..ways) |i| accumulators[i] = @splat(0);
    var offset: usize = 0;
    while (src.len - offset >= ways * D.N) : (offset += ways * D.N) {
        inline for (0..ways) |i| accumulators[i] +|= D.load(src[offset + i * D.N ..]);
    }
    var combined = accumulators[0];
    inline for (1..ways) |i| combined +|= accumulators[i];
    while (src.len - offset >= D.N) : (offset += D.N) combined +|= D.load(src[offset..]);
    // Saturating each lane first preserves min(total, maxInt(T)). Widen before
    // horizontal reduction: integer @reduce(.Add) itself is NOT saturating.
    // At most N lanes plus N-1 tail values fit u32 (native vectors <=512 bits).
    comptime std.debug.assert((2 * D.N - 1) * @as(u64, std.math.maxInt(T)) <= std.math.maxInt(u32));
    const Wide = @Vector(D.N, u32);
    var total: u32 = @reduce(.Add, @as(Wide, @intCast(combined)));
    for (src[offset..]) |value| total += value;
    return @intCast(@min(total, std.math.maxInt(T)));
}
