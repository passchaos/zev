const std = @import("std");
const blocks = @import("../block.zig");
const byte_ops = @import("compact_x86.zig");

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    return lanes == 32 and byte_ops.supported(T, lanes);
}

const Bytes = @Vector(32, u8);
const Sums = @Vector(4, u64);

inline fn sumsOfEight(value: Bytes) Sums {
    return @extern(*const fn (Bytes, Bytes) callconv(.c) Sums, .{
        .name = "llvm.x86.avx2.psad.bw",
    })(value, @splat(0));
}

// Each byte lane sees at most 255 batches before it is widened to u64.
noinline fn countLong(comptime D: type, src: []const D.T, comptime predicate: anytype) usize {
    const batch = 4 * D.N;
    // Count the unaligned prefix once, then align every batch to 32 bytes.
    const lead = -%@intFromPtr(src.ptr) & (D.N - 1);
    var prefix: usize = 0;
    if (lead != 0) {
        const bits: u32 = @bitCast(predicate(D, D.load(src)).lanes);
        prefix = @popCount(bits & ((@as(u32, 1) << @intCast(lead)) - 1));
    }
    // Reserve 1..128 bytes for the final group, including at exact boundaries.
    const batch_bytes = (src.len - lead - 1) / batch * batch;
    var remaining = src[lead..][0..batch_bytes];
    var totals: Sums = @splat(0);
    while (remaining.len != 0) {
        const bytes = @min(remaining.len, 255 * batch);
        var accumulators: [4]Bytes = @splat(@splat(0));
        var offset: usize = 0;
        while (offset < bytes) : (offset += batch) {
            inline for (&accumulators, 0..) |*acc, i| {
                const mask = predicate(D, D.load(remaining[offset + i * D.N ..]));
                acc.* +%= @intFromBool(!mask.lanes);
            }
        }
        inline for (accumulators) |acc| totals += sumsOfEight(acc);
        remaining = remaining[bytes..];
    }
    const misses: usize = @intCast(@reduce(.Add, totals));
    return prefix + (batch_bytes - misses) + countLastGroup(D, src, lead + batch_bytes, predicate);
}

// The final group has 1..128 bytes, with a full last vector available in src.
inline fn countLastGroup(comptime D: type, src: []const D.T, start: usize, comptime predicate: anytype) usize {
    const len = src.len - start;
    const bits: u32 = @bitCast(predicate(D, D.load(src[src.len - D.N ..])).lanes);
    var total: usize = @popCount(bits >> @as(u5, @truncate(-%len)));
    inline for (0..3) |i| {
        if (len > (i + 1) * D.N) total += predicate(D, D.load(src[start + i * D.N ..])).count();
    }
    return total;
}

// Both ends contain valid input. Count the shared bytes only in the first half.
inline fn countEnds(comptime T: type, comptime width: usize, src: []const T, comptime predicate: anytype) usize {
    const D = blocks.Block(T, .{ .fixed = 16 });
    const input = byte_ops.loadShort(T, width, src);
    const Bits = @Int(.unsigned, 2 * width);
    const bits: Bits = @truncate(@as(@Int(.unsigned, D.N), @bitCast(predicate(D, input).lanes)));
    const first: Bits = (1 << width) - 1;
    const overlap: std.math.Log2Int(Bits) = @intCast(2 * width - src.len);
    const active = first | ((first << width) << overlap);
    return @popCount(bits & active);
}

pub inline fn count(comptime T: type, src: []const T, comptime predicate: anytype) usize {
    const D = blocks.Block(T, .{ .fixed = 32 });
    if (src.len >= 1024) return countLong(D, src, predicate);
    var chunks = D.chunks(src.len);
    var total: usize = 0;
    while (chunks.full()) |block| total += predicate(D, block.load(src)).count();
    if (chunks.tail()) |tail| {
        if (tail.len == 1) return total + @intFromBool(predicate(D, D.splat(src[tail.offset])).lanes[0]);
        if (tail.offset != 0) {
            const last = D.load(src[src.len - D.N ..]);
            const bits: u32 = @bitCast(predicate(D, last).lanes);
            return total + @popCount(bits >> @intCast(D.N - tail.len));
        }
        if (src.len >= 16) {
            const Half = blocks.Block(T, .{ .fixed = 16 });
            const first = predicate(Half, Half.load(src)).count();
            if (src.len == 16) return first;
            const last: u16 = @bitCast(predicate(Half, Half.load(src[src.len - 16 ..])).lanes);
            return first + @popCount(last >> @intCast(32 - src.len));
        }
        if (src.len >= 8) return countEnds(T, 8, src, predicate);
        if (src.len >= 4) return countEnds(T, 4, src, predicate);
        return countEnds(T, 2, src, predicate);
    }

    return total;
}
