const std = @import("std");
const builtin = @import("builtin");
const blocks = @import("../block.zig");
const byte_ops = @import("compact_x86.zig");

const has_avx2 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
    std.Target.x86.featureSetHasAll(builtin.cpu.features, &.{ .avx2, .popcnt });

const has_neon = builtin.cpu.arch == .aarch64 and builtin.cpu.arch.endian() == .little and
    builtin.zig_backend == .stage2_llvm and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);

const has_sse2 = (builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse2)) or has_neon;

const has_popcnt = (builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
    std.Target.x86.featureSetHas(builtin.cpu.features, .popcnt)) or has_neon;

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    if (T != u8 and T != i8) return false;
    if (lanes == 32) return byte_ops.supported(T, lanes) or has_neon;
    if (lanes == 16) return !has_avx2 and has_sse2;
    return false;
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
    if (comptime !has_avx2) return count16(T, src, predicate);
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

const Bytes16 = @Vector(16, u8);
const Sums16 = @Vector(2, u64);

inline fn sumsOfEight16(value: Bytes16) Sums16 {
    if (comptime has_neon) {
        return .{ @import("../intrinsics/aarch64.zig").sumU8(value), 0 };
    }
    return @extern(*const fn (Bytes16, Bytes16) callconv(.c) Sums16, .{
        .name = "llvm.x86.sse2.psad.bw",
    })(value, @splat(0));
}

inline fn maskRaw16(selected: @Vector(16, bool)) Bytes16 {
    return @select(u8, selected, @as(Bytes16, @splat(255)), @as(Bytes16, @splat(0)));
}

inline fn accumulateMatches16(comptime D: type, src: []const D.T, comptime predicate: anytype) [4]Bytes16 {
    var sums: [4]Bytes16 = @splat(@splat(0));
    var cur = src.ptr;
    const end = cur + src.len;
    while (@intFromPtr(cur) < @intFromPtr(end)) : (cur += 4 * D.N) {
        inline for (&sums, 0..) |*sum, i| {
            const mask = predicate(D, D.load((cur + i * D.N)[0..D.N]));
            sum.* -%= maskRaw16(mask.lanes);
        }
    }
    return sums;
}

inline fn mediumMatches16(sums: [4]Bytes16) usize {
    const lanes = (sums[0] + sums[1]) + (sums[2] + sums[3]);
    return @intCast(@reduce(.Add, sumsOfEight16(lanes)));
}

// Sum 1..4 negated NEON byte masks (sum in [-64, 0]) via a single addv b + negate.
inline fn neonSumNeg16(neg_sum: Bytes16) usize {
    const r = asm ("addv b0, %[v].16b"
        : [out] "={v0}" (-> @Vector(16, i8)),
        : [v] "w" (neg_sum),
    );
    return @intCast(-@as(i32, r[0]));
}

// The final group has 1..64 bytes, with a full 16-byte last vector available in src.
inline fn countLastGroup16(comptime D: type, src: []const D.T, start: usize, comptime predicate: anytype) usize {
    const len = src.len - start;
    if (comptime has_neon) {
        if (len == D.N) {
            const m0 = maskRaw16(predicate(D, D.load(src[start..])).lanes);
            return neonSumNeg16(m0);
        }
        if (len == 4 * D.N) {
            const m0 = maskRaw16(predicate(D, D.load(src[start..])).lanes);
            const m1 = maskRaw16(predicate(D, D.load(src[start + D.N ..])).lanes);
            const m2 = maskRaw16(predicate(D, D.load(src[start + 2 * D.N ..])).lanes);
            const m3 = maskRaw16(predicate(D, D.load(src[start + 3 * D.N ..])).lanes);
            return neonSumNeg16((m0 +% m1) +% (m2 +% m3));
        }
        if (len == 2 * D.N) {
            const m0 = maskRaw16(predicate(D, D.load(src[start..])).lanes);
            const m1 = maskRaw16(predicate(D, D.load(src[start + D.N ..])).lanes);
            return neonSumNeg16(m0 +% m1);
        }
        const tail_bytes = @import("tail_aarch64.zig").activeBytes(16, 16 - (len & 15));
        var neg_sum: Bytes16 = if (len & 15 != 0)
            maskRaw16(predicate(D, D.load(src[src.len - D.N ..])).lanes) & ~tail_bytes
        else
            @splat(0);
        if (len >= D.N) neg_sum +%= maskRaw16(predicate(D, D.load(src[start..])).lanes);
        if (len >= 2 * D.N) neg_sum +%= maskRaw16(predicate(D, D.load(src[start + D.N ..])).lanes);
        if (len >= 3 * D.N) neg_sum +%= maskRaw16(predicate(D, D.load(src[start + 2 * D.N ..])).lanes);
        return neonSumNeg16(neg_sum);
    }
    if (len == D.N) {
        return @popCount(byte_ops.maskBits(D.N, predicate(D, D.load(src[start..])).lanes));
    }
    if (len == 2 * D.N) {
        const b0 = byte_ops.maskBits(D.N, predicate(D, D.load(src[start..])).lanes);
        const b1 = byte_ops.maskBits(D.N, predicate(D, D.load(src[start + D.N ..])).lanes);
        return @popCount((b1 << 16) | b0);
    }
    if (len == 4 * D.N) {
        if (comptime !has_popcnt) {
            var sums: [4]Bytes16 = undefined;
            inline for (&sums, 0..) |*sum, i| {
                const mask = predicate(D, D.load(src[start + i * D.N ..]));
                sum.* = @as(Bytes16, @splat(0)) -% maskRaw16(mask.lanes);
            }
            return mediumMatches16(sums);
        }
        const b0: u64 = byte_ops.maskBits(D.N, predicate(D, D.load(src[start..])).lanes);
        const b1: u64 = byte_ops.maskBits(D.N, predicate(D, D.load(src[start + D.N ..])).lanes);
        const b2: u64 = byte_ops.maskBits(D.N, predicate(D, D.load(src[start + 2 * D.N ..])).lanes);
        const b3: u64 = byte_ops.maskBits(D.N, predicate(D, D.load(src[start + 3 * D.N ..])).lanes);
        return @popCount((b0 | (b1 << 16)) | ((b2 | (b3 << 16)) << 32));
    }
    const b_last = byte_ops.maskBits(D.N, predicate(D, D.load(src[src.len - D.N ..])).lanes) >> @as(u4, @truncate(-%len));
    if (len <= D.N) return @popCount(b_last);
    if (len <= 2 * D.N) {
        const b0 = byte_ops.maskBits(D.N, predicate(D, D.load(src[start..])).lanes);
        return @popCount((b0 << 16) | b_last);
    }
    var combined: u64 = b_last;
    inline for (0..3) |i| {
        if (len > (i + 1) * D.N) {
            const bi = byte_ops.maskBits(D.N, predicate(D, D.load(src[start + i * D.N ..])).lanes);
            combined |= @as(u64, bi) << @intCast((i + 1) * 16);
        }
    }
    return @popCount(combined);
}

noinline fn countMedium16(comptime D: type, ptr: [*]const D.T, len: usize, comptime predicate: anytype) align(64) usize {
    const src = ptr[0..len];
    const group = 4 * D.N;
    const lead = if (src.len >= 3 * group) -%@intFromPtr(src.ptr) & (D.N - 1) else 0;
    var prefix: usize = 0;
    if (lead != 0) {
        const first_bits = byte_ops.maskBits(D.N, predicate(D, D.load(src)).lanes);
        prefix = @popCount(first_bits & ((@as(u32, 1) << @intCast(lead)) - 1));
    } else if (src.len % group == 0) {
        return mediumMatches16(accumulateMatches16(D, src, predicate));
    }
    if (comptime has_popcnt) {
        const batch_bytes = (src.len - lead - 1) / group * group;
        const sums = accumulateMatches16(D, src[lead..][0..batch_bytes], predicate);
        return prefix + mediumMatches16(sums) + countLastGroup16(D, src, lead + batch_bytes, predicate);
    }
    const aligned = src[lead..];
    const groups = aligned.len / group;
    var sums = accumulateMatches16(D, aligned[0 .. groups * group], predicate);
    const rem = aligned[groups * group ..];
    if (rem.len >= 2 * D.N) {
        inline for (0..2) |i| {
            const mask = predicate(D, D.load(rem[i * D.N ..]));
            sums[i] -%= maskRaw16(mask.lanes);
        }
    }
    if (rem.len & D.N != 0) {
        const mask = predicate(D, D.load(rem[rem.len & (2 * D.N) ..]));
        sums[2] -%= maskRaw16(mask.lanes);
    }
    var total = prefix + mediumMatches16(sums);
    if (rem.len & (D.N - 1) != 0) {
        const last = byte_ops.maskBits(D.N, predicate(D, D.load(src[src.len - D.N ..])).lanes);
        total += @popCount(last >> @as(u4, @truncate(-%rem.len)));
    }
    return total;
}

noinline fn countLong16(comptime D: type, ptr: [*]const D.T, len: usize, comptime predicate: anytype) align(64) usize {
    const src = ptr[0..len];
    const batch = 4 * D.N;
    const lead = -%@intFromPtr(src.ptr) & (D.N - 1);
    var prefix: usize = 0;
    if (lead != 0) {
        const bits = byte_ops.maskBits(D.N, predicate(D, D.load(src)).lanes);
        prefix = @popCount(bits & ((@as(u32, 1) << @intCast(lead)) - 1));
    }
    // Reserve 1..64 bytes for the final group, including at exact boundaries.
    const batch_bytes = (src.len - lead - 1) / batch * batch;
    var remaining = src[lead..][0..batch_bytes];
    var totals: Sums16 = @splat(0);
    while (remaining.len != 0) {
        const bytes = @min(remaining.len, 255 * batch);
        const sums = accumulateMatches16(D, remaining[0..bytes], predicate);
        inline for (sums) |sum| totals += sumsOfEight16(sum);
        remaining = remaining[bytes..];
    }
    const matches: usize = @intCast(@reduce(.Add, totals));
    return prefix + matches + countLastGroup16(D, src, lead + batch_bytes, predicate);
}

inline fn count16(comptime T: type, src: []const T, comptime predicate: anytype) usize {
    const D = blocks.Block(T, .{ .fixed = 16 });
    if (src.len < D.N) {
        @branchHint(.unlikely);
        if (src.len == 0) return 0;
        if (src.len >= 8) return countEnds(T, 8, src, predicate);
        if (src.len >= 4) return countEnds(T, 4, src, predicate);
        if (src.len >= 2) return countEnds(T, 2, src, predicate);
        return @intFromBool(predicate(D, D.splat(src[0])).lanes[0]);
    }
    if (src.len <= 4 * D.N) return countLastGroup16(D, src, 0, predicate);
    if (src.len > 63 * (4 * D.N)) return countLong16(D, src.ptr, src.len, predicate);
    return countMedium16(D, src.ptr, src.len, predicate);
}
