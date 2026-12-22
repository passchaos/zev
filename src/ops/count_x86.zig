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

inline fn accumulateMisses(comptime D: type, src: []const D.T, comptime predicate: anytype) [4]Bytes {
    var sums: [4]Bytes = @splat(@splat(0));
    var offset: usize = 0;
    while (offset < src.len) : (offset += 4 * D.N) {
        inline for (&sums, 0..) |*sum, i| {
            const mask = predicate(D, D.load(src[offset + i * D.N ..]));
            sum.* +%= @intFromBool(!mask.lanes);
        }
    }
    return sums;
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
        const sums = accumulateMisses(D, remaining[0..bytes], predicate);
        inline for (sums) |sum| totals += sumsOfEight(sum);
        remaining = remaining[bytes..];
    }
    const misses: usize = @intCast(@reduce(.Add, totals));
    return prefix + (batch_bytes - misses) + countLastGroup(D, src, lead + batch_bytes, predicate);
}

// Below 1024 bytes, all four chains together count at most 31 misses per lane.
inline fn mediumMisses(sums: [4]Bytes) usize {
    const lanes = (sums[0] + sums[1]) + (sums[2] + sums[3]);
    return @intCast(@reduce(.Add, sumsOfEight(lanes)));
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

// Placing the suffix first puts each input byte exactly once in the low src.len lanes.
inline fn countEnds(comptime T: type, comptime width: usize, src: []const T, comptime predicate: anytype) usize {
    const D = blocks.Block(T, .{ .fixed = 16 });
    const first = src[0..width];
    const last = src[src.len - width ..][0..width];
    const bits = byte_ops.maskBits(D.N, predicate(D, byte_ops.loadPair(T, width, last, first)).lanes);
    const active = (@as(u32, 1) << @intCast(src.len)) - 1;
    return @popCount(bits & active);
}

pub inline fn count(comptime T: type, src: []const T, comptime predicate: anytype) usize {
    const D = blocks.Block(T, .{ .fixed = 32 });
    if (src.len < D.N) {
        if (src.len < 4) {
            var matches: usize = 0;
            for (src) |value| matches += @intFromBool(predicate(D, D.splat(value)).lanes[0]);
            return matches;
        }
        if (src.len >= 16) {
            const Half = blocks.Block(T, .{ .fixed = 16 });
            const suffix = predicate(Half, Half.load(src[src.len - Half.N ..])).count();
            if (src.len == Half.N) return suffix;
            const bits = byte_ops.maskBits(Half.N, predicate(Half, Half.load(src)).lanes);
            const extra = (@as(u32, 1) << @as(u4, @truncate(src.len))) - 1;
            return suffix + @popCount(bits & extra);
        }
        if (src.len >= 8) return countEnds(T, 8, src, predicate);
        return countEnds(T, 4, src, predicate);
    }
    if (src.len <= 4 * D.N) return countLastGroup(D, src, 0, predicate);
    if (src.len >= 1024) return countLong(D, src, predicate);
    return countMedium(D, src, predicate);
}

noinline fn countMedium(comptime D: type, src: []const D.T, comptime predicate: anytype) align(64) usize {
    const group = 4 * D.N;
    const pair_bytes = 2 * D.N;
    if (src.len <= 2 * group + pair_bytes) {
        var misses: usize = 0;
        inline for (0..4) |i| {
            const mask = predicate(D, D.load(src[i * D.N ..]));
            misses += @popCount(@as(u32, @bitCast(!mask.lanes)));
        }
        if (src.len == group + 1) return group - misses + @intFromBool(predicate(D, D.splat(src[group])).lanes[0]);
        // Count whole pairs only when at least one byte follows them.
        inline for (0..2) |pair| {
            const start = group + pair * pair_bytes;
            if (src.len > start + pair_bytes) {
                inline for (0..2) |i| {
                    const mask = predicate(D, D.load(src[start + i * D.N ..]));
                    misses += @popCount(@as(u32, @bitCast(!mask.lanes)));
                }
            }
        }
        const rest = (src.len - 1) % pair_bytes + 1;
        if (rest == 1) return src.len - 1 - misses + @intFromBool(predicate(D, D.splat(src[src.len - 1])).lanes[0]);
        const lo: u32 = @bitCast(!predicate(D, D.load(src[src.len - 2 * D.N ..])).lanes);
        const hi: u32 = @bitCast(!predicate(D, D.load(src[src.len - D.N ..])).lanes);
        const last = @as(u64, hi) << 32 | lo;
        return src.len - misses - @popCount(last >> @as(u6, @truncate(-%rest)));
    }
    const lead = if (src.len >= 3 * group) -%@intFromPtr(src.ptr) & (D.N - 1) else 0;
    var prefix: usize = 0;
    if (lead != 0) {
        const first_bits: u32 = @bitCast(predicate(D, D.load(src)).lanes);
        prefix = @popCount(first_bits & ((@as(u32, 1) << @intCast(lead)) - 1));
    } else if (src.len % group == 0) {
        // The input consists entirely of aligned four-vector groups.
        return src.len - mediumMisses(accumulateMisses(D, src, predicate));
    }
    const vectors = (src.len - lead - 1) / D.N;
    const groups = vectors / 4;
    const aligned = src[lead..];
    var sums = accumulateMisses(D, aligned[0 .. groups * group], predicate);
    // The 0..3 remaining vectors consist of an optional leading pair and an optional final vector.
    if (vectors & 2 != 0) {
        inline for (0..2) |i| {
            const mask = predicate(D, D.load(aligned[groups * group + i * D.N ..]));
            sums[i] +%= @intFromBool(!mask.lanes);
        }
    }
    if (vectors & 1 != 0) {
        const mask = predicate(D, D.load(aligned[(vectors - 1) * D.N ..]));
        sums[2] +%= @intFromBool(!mask.lanes);
    }
    const misses = mediumMisses(sums);
    const last: u32 = @bitCast(predicate(D, D.load(src[src.len - D.N ..])).lanes);
    return prefix + (vectors * D.N - misses) + @popCount(last >> @as(u5, @truncate(-%aligned.len)));
}
