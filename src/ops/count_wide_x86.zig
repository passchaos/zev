//! Public x86-64 SSE2/SSE4.2/AVX2 wide (16/32/64-bit) `z.countIf` façade,
//! multi-accumulator bulk loops, and cold overflow flush engine.
const blocks = @import("../block.zig");
const tails = @import("count_wide_tails_x86.zig");

const has_avx2 = tails.has_avx2;
const has_sse2 = tails.has_sse2;
const has_sse42 = tails.has_sse42;
const bitsPerLane = tails.bitsPerLane;
const laneShift = tails.laneShift;
const maskRaw = tails.maskRaw;
const maskBits = tails.maskBits;
const dropShift = tails.dropShift;
const countShort = tails.countShort;
const countSmallGroup = tails.countSmallGroup;
const countMediumGroup = tails.countMediumGroup;

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    const is_wide = T == u16 or T == i16 or T == u32 or T == i32 or T == f32 or T == u64 or T == i64 or T == f64;
    if (!is_wide) return false;
    const bytes = lanes * @sizeOf(T);
    if (has_avx2 and bytes == 32) return true;
    if (!has_avx2 and has_sse2 and (bytes == 16 or (tails.has_neon and bytes == 32))) return true;
    return false;
}

inline fn reduceAcc4(
    comptime T: type,
    comptime lanes: usize,
    a0: @Vector(lanes, @Int(.unsigned, @bitSizeOf(T))),
    a1: @Vector(lanes, @Int(.unsigned, @bitSizeOf(T))),
    a2: @Vector(lanes, @Int(.unsigned, @bitSizeOf(T))),
    a3: @Vector(lanes, @Int(.unsigned, @bitSizeOf(T))),
) usize {
    const sum = (a0 +% a1) +% (a2 +% a3);
    if (comptime @sizeOf(T) == 2) {
        if (comptime tails.has_neon) {
            const widened: @Vector(lanes, u32) = sum;
            return @intCast(@reduce(.Add, widened));
        }
        const ones: @Vector(lanes, i16) = @splat(1);
        const pairs: @Vector(lanes / 2, i32) = if (comptime lanes == 16)
            @extern(*const fn (@Vector(16, i16), @Vector(16, i16)) callconv(.c) @Vector(8, i32), .{
                .name = "llvm.x86.avx2.pmadd.wd",
            })(@bitCast(sum), ones)
        else
            @extern(*const fn (@Vector(8, i16), @Vector(8, i16)) callconv(.c) @Vector(4, i32), .{
                .name = "llvm.x86.sse2.pmadd.wd",
            })(@bitCast(sum), ones);
        return @intCast(@reduce(.Add, @as(@Vector(lanes / 2, u32), @bitCast(pairs))));
    }
    return @intCast(@reduce(.Add, sum));
}

inline fn maxSingleBatches(comptime T: type) comptime_int {
    // 16-bit: 4 * 8190 + 3 = 32763 <= maxInt(i16) (32767) -> single signed pmaddwd never overflows.
    // 32-bit: 8 * (4 * 2^26 + 3) < maxInt(u32) -> single u32 horizontal reduction never overflows.
    return if (@sizeOf(T) == 2) 8190 else (1 << 26);
}

inline fn accumulateSinglePass(
    comptime T: type,
    comptime N: usize,
    cur_in: [*]const T,
    rem_in: usize,
    src: []const T,
    comptime guaranteed_nonempty: bool,
    comptime predicate: anytype,
) usize {
    const D = blocks.Block(T, .{ .fixed = N });
    const U = @Int(.unsigned, @bitSizeOf(T));
    const Acc = @Vector(N, U);
    const step8 = 8 * N;
    const step4 = 4 * N;

    var cur = cur_in;
    var rem = rem_in;

    if (comptime !has_sse42 and (T == u64 or T == i64) and N == 2) {
        var total: usize = 0;
        const n4 = rem & ~@as(usize, step4 - 1);
        const end = cur + n4;
        if (guaranteed_nonempty) {
            while (true) {
                inline for (0..4) |k| {
                    const b = maskBits(T, N, predicate(D, D.load((cur + k * N)[0..N])).lanes);
                    total += b - (b >> 1);
                }
                cur += step4;
                if (@intFromPtr(cur) >= @intFromPtr(end)) break;
            }
        } else {
            while (@intFromPtr(cur) < @intFromPtr(end)) : (cur += step4) {
                inline for (0..4) |k| {
                    const b = maskBits(T, N, predicate(D, D.load((cur + k * N)[0..N])).lanes);
                    total += b - (b >> 1);
                }
            }
        }
        rem &= step4 - 1;
        while (rem >= N) {
            const b = maskBits(T, N, predicate(D, D.load(cur[0..N])).lanes);
            total += b - (b >> 1);
            cur += N;
            rem -= N;
        }
        if (rem != 0) {
            const b_last = maskBits(T, N, predicate(D, D.load(src[src.len - N ..])).lanes) >> dropShift(T, N, rem);
            total += b_last;
        }
        return total;
    }

    var a0: Acc = @splat(0);
    var a1: Acc = @splat(0);
    var a2: Acc = @splat(0);
    var a3: Acc = @splat(0);

    if (comptime @sizeOf(T) == 2) {
        const n4 = rem & ~@as(usize, step4 - 1);
        const end = cur + n4;
        if (guaranteed_nonempty) {
            while (true) {
                inline for (.{ &a0, &a1, &a2, &a3 }, 0..) |acc, k| {
                    acc.* -%= maskRaw(T, N, predicate(D, D.load((cur + k * N)[0..N])).lanes);
                }
                cur += step4;
                if (@intFromPtr(cur) >= @intFromPtr(end)) break;
            }
        } else {
            while (@intFromPtr(cur) < @intFromPtr(end)) : (cur += step4) {
                inline for (.{ &a0, &a1, &a2, &a3 }, 0..) |acc, k| {
                    acc.* -%= maskRaw(T, N, predicate(D, D.load((cur + k * N)[0..N])).lanes);
                }
            }
        }
        rem &= step4 - 1;
    } else {
        const n8 = rem & ~@as(usize, step8 - 1);
        const end = cur + n8;
        if (guaranteed_nonempty) {
            while (true) {
                inline for (0..2) |half| {
                    inline for (.{ &a0, &a1, &a2, &a3 }, 0..) |acc, k| {
                        acc.* -%= maskRaw(T, N, predicate(D, D.load((cur + (half * 4 + k) * N)[0..N])).lanes);
                    }
                }
                cur += step8;
                if (@intFromPtr(cur) >= @intFromPtr(end)) break;
            }
        } else {
            while (@intFromPtr(cur) < @intFromPtr(end)) : (cur += step8) {
                inline for (0..2) |half| {
                    inline for (.{ &a0, &a1, &a2, &a3 }, 0..) |acc, k| {
                        acc.* -%= maskRaw(T, N, predicate(D, D.load((cur + (half * 4 + k) * N)[0..N])).lanes);
                    }
                }
            }
        }
        rem &= step8 - 1;
    }

    if (rem >= N) {
        if (comptime @sizeOf(T) != 2) {
            if (rem >= step4) {
                inline for (.{ &a0, &a1, &a2, &a3 }, 0..) |acc, k| {
                    acc.* -%= maskRaw(T, N, predicate(D, D.load((cur + k * N)[0..N])).lanes);
                }
                cur += step4;
                rem -= step4;
            }
        }
        if (rem >= 2 * N) {
            a0 -%= maskRaw(T, N, predicate(D, D.load(cur[0..N])).lanes);
            a1 -%= maskRaw(T, N, predicate(D, D.load((cur + N)[0..N])).lanes);
            cur += 2 * N;
            rem -= 2 * N;
        }
        if (rem >= N) {
            a2 -%= maskRaw(T, N, predicate(D, D.load(cur[0..N])).lanes);
            rem -= N;
        }
    }

    var total = reduceAcc4(T, N, a0, a1, a2, a3);
    if (rem != 0) {
        const b_last = maskBits(T, N, predicate(D, D.load(src[src.len - N ..])).lanes) >> dropShift(T, N, rem);
        if (comptime @sizeOf(T) == 8 and N == 2) {
            total += b_last;
        } else {
            total += @as(usize, @popCount(b_last)) >> laneShift(T);
        }
    }
    return total;
}

noinline fn countHugeTail(
    comptime T: type,
    comptime N: usize,
    cur_in: [*]const T,
    rem_in: usize,
    src_ptr: [*]const T,
    src_len: usize,
    prefix: usize,
    comptime predicate: anytype,
) usize {
    const D = blocks.Block(T, .{ .fixed = N });
    const U = @Int(.unsigned, @bitSizeOf(T));
    const Acc = @Vector(N, U);
    const step4 = 4 * N;
    const max_chunk = maxSingleBatches(T) * step4;

    var cur = cur_in;
    var rem = rem_in;
    var total = prefix;
    while (rem > max_chunk) {
        var a0: Acc = @splat(0);
        var a1: Acc = @splat(0);
        var a2: Acc = @splat(0);
        var a3: Acc = @splat(0);
        const end = cur + max_chunk;
        while (@intFromPtr(cur) < @intFromPtr(end)) : (cur += step4) {
            inline for (.{ &a0, &a1, &a2, &a3 }, 0..) |acc, k| {
                acc.* -%= maskRaw(T, N, predicate(D, D.load((cur + k * N)[0..N])).lanes);
            }
        }
        total += reduceAcc4(T, N, a0, a1, a2, a3);
        rem -= max_chunk;
    }
    return total + accumulateSinglePass(T, N, cur, rem, src_ptr[0..src_len], false, predicate);
}

pub inline fn count(comptime T: type, src: []const T, comptime predicate: anytype) usize {
    const vec_bytes: usize = if (comptime has_avx2) 32 else 16;
    const N = vec_bytes / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });

    // Single top-level check lets medium/large slices (>8 vectors) fall straight into the hot loop.
    if (src.len <= 8 * N) {
        if (src.len <= 4 * N) {
            if (src.len < N) return countShort(T, vec_bytes, src, predicate);
            return countSmallGroup(D, src, 0, predicate);
        }
        return countMediumGroup(D, src, predicate);
    }

    var prefix: usize = 0;
    var cur = src.ptr;
    var rem = src.len;

    if (src.len >= 64 * N) {
        const lead_bytes = -%@intFromPtr(src.ptr) & (vec_bytes - 1);
        if (lead_bytes != 0) {
            const lead = lead_bytes / @sizeOf(T);
            const bits = maskBits(T, N, predicate(D, D.load(src)).lanes);
            const active = (@as(u32, 1) << @intCast(lead * bitsPerLane(T))) - 1;
            prefix = if (comptime @sizeOf(T) == 8 and N == 2)
                bits & active
            else
                @as(usize, @popCount(bits & active)) >> laneShift(T);
            cur += lead;
            rem -= lead;
        }
        if (comptime @sizeOf(T) != 8) {
            const max_chunk = maxSingleBatches(T) * (4 * N);
            if (rem > max_chunk) {
                @branchHint(.cold);
                return countHugeTail(T, N, cur, rem, src.ptr, src.len, prefix, predicate);
            }
        }
    }

    return prefix + accumulateSinglePass(T, N, cur, rem, src, true, predicate);
}
