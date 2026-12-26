//! x86-64 integer extrema façade (SSE2 / SSE4.1 / SSE4.2 / AVX2) and 8/16/32-bit narrow kernels.
const std = @import("std");
const qword = @import("minmax_qword_x86.zig");

const has_sse41 = qword.has_sse41;
const has_avx2 = qword.has_avx2;

pub const supported = qword.has_sse2;

const loadV = qword.loadV;
const tiny3 = qword.tiny3;
const pairBit = qword.pairBit;
const shortSub128 = qword.shortSub128;
const reduce128 = qword.reduce128;
const reduce256 = qword.reduce256;

/// Non-empty integer extrema fast path for x86-64 (SSE2 / SSE4.1 / SSE4.2 / AVX2).
/// Caller guarantees `src.len >= 1` and `!@inComptime()`.
/// Uses scalar out-parameters internally so Zig emits a single struct return
/// with zero stack spills on short/medium paths.
pub inline fn minMaxNonEmpty(comptime T: type, comptime Result: type, src: []const T) Result {
    var min_val: T = undefined;
    var max_val: T = undefined;
    if (comptime @bitSizeOf(T) == 64) {
        qword.minMax64(T, src.ptr, src.len, &min_val, &max_val);
    } else if (comptime has_avx2) {
        avx2MinMaxNarrow(T, src.ptr, src.len, &min_val, &max_val);
    } else {
        sseMinMaxNarrow(T, src.ptr, src.len, &min_val, &max_val);
    }
    return .{ .minimum = min_val, .maximum = max_val };
}

// ============================================================================
// 8/16/32-bit AVX2:
// - Non-loop fast paths up to 8*N (zero frame setup / callee-saved pushes)
// - 4-acc pairwise 2x unrolled (256B/iter, power-of-two stride -> zero mulxq)
// - Strictly in-bounds L2 prefetch (>= 32 KiB) for peak L2 bandwidth on P & E cores
// ============================================================================

inline fn stepPairwise4x2(
    comptime T: type,
    comptime N: usize,
    p: [*]const T,
    min0: *@Vector(N, T),
    max0: *@Vector(N, T),
    min1: *@Vector(N, T),
    max1: *@Vector(N, T),
    min2: *@Vector(N, T),
    max2: *@Vector(N, T),
    min3: *@Vector(N, T),
    max3: *@Vector(N, T),
) void {
    const V = @Vector(N, T);
    const a0 = loadV(V, p + 0 * N);
    const b0 = loadV(V, p + 4 * N);
    min0.* = @min(min0.*, @min(a0, b0));
    max0.* = @max(max0.*, @max(a0, b0));
    const a1 = loadV(V, p + 1 * N);
    const b1 = loadV(V, p + 5 * N);
    min1.* = @min(min1.*, @min(a1, b1));
    max1.* = @max(max1.*, @max(a1, b1));
    const a2 = loadV(V, p + 2 * N);
    const b2 = loadV(V, p + 6 * N);
    min2.* = @min(min2.*, @min(a2, b2));
    max2.* = @max(max2.*, @max(a2, b2));
    const a3 = loadV(V, p + 3 * N);
    const b3 = loadV(V, p + 7 * N);
    min3.* = @min(min3.*, @min(a3, b3));
    max3.* = @max(max3.*, @max(a3, b3));
}

inline fn avx2MinMaxNarrow(comptime T: type, ptr: [*]const T, len: usize, min_out: *T, max_out: *T) void {
    const N: usize = 32 / @sizeOf(T);
    const Nh: usize = 16 / @sizeOf(T);
    const V = @Vector(N, T);
    const Vh = @Vector(Nh, T);

    if (len < 4) {
        tiny3(T, ptr, len, min_out, max_out);
        return;
    }
    if (len <= N) {
        if (len >= Nh) {
            const a = loadV(Vh, ptr);
            const b = loadV(Vh, ptr + len - Nh);
            reduce128(T, @min(a, b), @max(a, b), min_out, max_out);
            return;
        }
        shortSub128(T, ptr, len, min_out, max_out);
        return;
    }
    if (len <= 2 * N) {
        const a = loadV(V, ptr);
        const b = loadV(V, ptr + len - N);
        reduce256(T, @min(a, b), @max(a, b), min_out, max_out);
        return;
    }
    if (len <= 4 * N) {
        const a = loadV(V, ptr);
        const b = loadV(V, ptr + N);
        const c = loadV(V, ptr + len - 2 * N);
        const d = loadV(V, ptr + len - N);
        reduce256(T, @min(@min(a, b), @min(c, d)), @max(@max(a, b), @max(c, d)), min_out, max_out);
        return;
    }
    if (len <= 8 * N) {
        const a0 = loadV(V, ptr);
        const a1 = loadV(V, ptr + N);
        const a2 = loadV(V, ptr + 2 * N);
        const a3 = loadV(V, ptr + 3 * N);
        const lo01 = @min(a0, a1);
        const hi01 = @max(a0, a1);
        const lo23 = @min(a2, a3);
        const hi23 = @max(a2, a3);
        if (len <= 5 * N) {
            const tail = loadV(V, ptr + len - N);
            reduce256(T, @min(@min(lo01, lo23), tail), @max(@max(hi01, hi23), tail), min_out, max_out);
            return;
        }
        const b0 = loadV(V, ptr + len - 4 * N);
        const b1 = loadV(V, ptr + len - 3 * N);
        const b2 = loadV(V, ptr + len - 2 * N);
        const b3 = loadV(V, ptr + len - N);
        reduce256(
            T,
            @min(@min(lo01, lo23), @min(@min(b0, b1), @min(b2, b3))),
            @max(@max(hi01, hi23), @max(@max(b0, b1), @max(b2, b3))),
            min_out,
            max_out,
        );
        return;
    }

    // Bulk path (len > 8*N): 4-acc pairwise 256B/iter loop (power-of-two stride -> zero mulxq).
    const init_a0 = loadV(V, ptr + 0 * N);
    const init_b0 = loadV(V, ptr + 4 * N);
    var min0 = @min(init_a0, init_b0);
    var max0 = @max(init_a0, init_b0);
    const init_a1 = loadV(V, ptr + 1 * N);
    const init_b1 = loadV(V, ptr + 5 * N);
    var min1 = @min(init_a1, init_b1);
    var max1 = @max(init_a1, init_b1);
    const init_a2 = loadV(V, ptr + 2 * N);
    const init_b2 = loadV(V, ptr + 6 * N);
    var min2 = @min(init_a2, init_b2);
    var max2 = @max(init_a2, init_b2);
    const init_a3 = loadV(V, ptr + 3 * N);
    const init_b3 = loadV(V, ptr + 7 * N);
    var min3 = @min(init_a3, init_b3);
    var max3 = @max(init_a3, init_b3);
    var p = ptr + 8 * N;
    var rem = len - 8 * N;

    if (rem >= 8 * N) {
        // For L2-sized inputs (>= 32 KiB), issue strictly in-bounds prefetches 512B ahead.
        if (rem >= 32768 / @sizeOf(T)) {
            @branchHint(.unlikely);
            while (rem >= 24 * N) : ({
                p += 8 * N;
                rem -= 8 * N;
            }) {
                @prefetch(p + 16 * N, .{ .rw = .read, .locality = 3, .cache = .data });
                @prefetch(p + 18 * N, .{ .rw = .read, .locality = 3, .cache = .data });
                @prefetch(p + 20 * N, .{ .rw = .read, .locality = 3, .cache = .data });
                @prefetch(p + 22 * N, .{ .rw = .read, .locality = 3, .cache = .data });
                stepPairwise4x2(T, N, p, &min0, &max0, &min1, &max1, &min2, &max2, &min3, &max3);
            }
        }
        while (rem >= 8 * N) : ({
            p += 8 * N;
            rem -= 8 * N;
        }) {
            stepPairwise4x2(T, N, p, &min0, &max0, &min1, &max1, &min2, &max2, &min3, &max3);
        }
    }
    // Straight-line tail (0 <= rem < 8*N): zero tail loop, zero auto-unroll bloat.
    if (rem != 0) {
        if (rem > 4 * N) {
            const a0 = loadV(V, p);
            min0 = @min(min0, a0);
            max0 = @max(max0, a0);
            const a1 = loadV(V, p + N);
            min1 = @min(min1, a1);
            max1 = @max(max1, a1);
            const a2 = loadV(V, p + 2 * N);
            min2 = @min(min2, a2);
            max2 = @max(max2, a2);
            const a3 = loadV(V, p + 3 * N);
            min3 = @min(min3, a3);
            max3 = @max(max3, a3);
            p += 4 * N;
            rem -= 4 * N;
        }
        if (rem > 2 * N) {
            const v0 = loadV(V, p);
            min0 = @min(min0, v0);
            max0 = @max(max0, v0);
            const v1 = loadV(V, p + N);
            min1 = @min(min1, v1);
            max1 = @max(max1, v1);
            p += 2 * N;
            rem -= 2 * N;
        }
        if (rem > N) {
            const v2 = loadV(V, p);
            min2 = @min(min2, v2);
            max2 = @max(max2, v2);
        }
        const v3 = loadV(V, ptr + len - N);
        min3 = @min(min3, v3);
        max3 = @max(max3, v3);
    }
    reduce256(T, @min(@min(min0, min1), @min(min2, min3)), @max(@max(max0, max1), @max(max2, max3)), min_out, max_out);
}

// ============================================================================
// 8/16/32-bit SSE2 (baseline) & SSE4.1 (v2)
// ============================================================================

inline fn sseMinMaxNarrow(comptime T: type, ptr: [*]const T, len: usize, min_out: *T, max_out: *T) void {
    const N: usize = 16 / @sizeOf(T);
    const need_bias = comptime (!has_sse41 and (T == i8 or T == u16 or T == u32));
    const WorkT = if (!need_bias) T else switch (T) {
        i8 => u8,
        u16 => i16,
        u32 => i32,
        else => unreachable,
    };
    const U = @Int(.unsigned, @bitSizeOf(T));
    const SIGN: U = @as(U, 1) << (@bitSizeOf(T) - 1);
    const V = @Vector(N, WorkT);
    const VU = @Vector(N, U);

    const Ops = struct {
        inline fn load(q: [*]const T) V {
            if (comptime !need_bias) return loadV(V, q);
            const raw: VU = @bitCast(loadV(@Vector(N, T), q));
            return @bitCast(raw ^ @as(VU, @splat(SIGN)));
        }
        inline fn unbias(v: WorkT) T {
            if (comptime !need_bias) return v;
            return @bitCast(@as(U, @bitCast(v)) ^ SIGN);
        }
        inline fn finish(lo: V, hi: V, lo_out: *T, hi_out: *T) void {
            lo_out.* = unbias(@reduce(.Min, lo));
            hi_out.* = unbias(@reduce(.Max, hi));
        }
    };

    if (len < 4) {
        tiny3(T, ptr, len, min_out, max_out);
        return;
    }
    if (len < N) {
        if (comptime has_sse41 and @sizeOf(T) <= 2) {
            shortSub128(T, ptr, len, min_out, max_out);
            return;
        }
        var lo = ptr[0];
        var hi = lo;
        for (1..len) |i| {
            lo = @min(lo, ptr[i]);
            hi = @max(hi, ptr[i]);
        }
        min_out.* = lo;
        max_out.* = hi;
        return;
    }
    if (len <= 2 * N) {
        const a = Ops.load(ptr);
        const b = Ops.load(ptr + len - N);
        Ops.finish(@min(a, b), @max(a, b), min_out, max_out);
        return;
    }
    if (len <= 4 * N) {
        const a = Ops.load(ptr);
        const b = Ops.load(ptr + N);
        const c = Ops.load(ptr + len - 2 * N);
        const d = Ops.load(ptr + len - N);
        Ops.finish(@min(@min(a, b), @min(c, d)), @max(@max(a, b), @max(c, d)), min_out, max_out);
        return;
    }
    if (comptime !has_sse41 and (T == i32 or T == u32)) {
        const init0 = pairBit(V, Ops.load(ptr), Ops.load(ptr + 4));
        const init1 = pairBit(V, Ops.load(ptr + 8), Ops.load(ptr + 12));
        var min0 = init0.lo;
        var max0 = init0.hi;
        var min1 = init1.lo;
        var max1 = init1.hi;
        var p = ptr + 16;
        const end = ptr + (len & ~@as(usize, 15));
        while (p != end) : (p += 16) {
            const p0 = pairBit(V, Ops.load(p), Ops.load(p + 4));
            const p1 = pairBit(V, Ops.load(p + 8), Ops.load(p + 12));
            min0 = @min(min0, p0.lo);
            max0 = @max(max0, p0.hi);
            min1 = @min(min1, p1.lo);
            max1 = @max(max1, p1.hi);
        }
        const rem = len & 15;
        if (rem != 0) {
            var r = rem;
            if (r > 8) {
                const p0 = pairBit(V, Ops.load(p), Ops.load(p + 4));
                min0 = @min(min0, p0.lo);
                max0 = @max(max0, p0.hi);
                p += 8;
                r -= 8;
            }
            if (r > 4) {
                const p1 = pairBit(V, Ops.load(p), Ops.load(ptr + len - 4));
                min1 = @min(min1, p1.lo);
                max1 = @max(max1, p1.hi);
            } else {
                const v = Ops.load(ptr + len - 4);
                min1 = @min(min1, v);
                max1 = @max(max1, v);
            }
        }
        Ops.finish(@min(min0, min1), @max(max0, max1), min_out, max_out);
        return;
    }
    var min0 = Ops.load(ptr);
    var max0 = min0;
    var min1 = Ops.load(ptr + N);
    var max1 = min1;
    var min2 = Ops.load(ptr + 2 * N);
    var max2 = min2;
    var p = ptr + 3 * N;
    var rem = len - 3 * N;
    while (rem >= 3 * N) : ({
        p += 3 * N;
        rem -= 3 * N;
    }) {
        const v0 = Ops.load(p);
        min0 = @min(min0, v0);
        max0 = @max(max0, v0);
        const v1 = Ops.load(p + N);
        min1 = @min(min1, v1);
        max1 = @max(max1, v1);
        const v2 = Ops.load(p + 2 * N);
        min2 = @min(min2, v2);
        max2 = @max(max2, v2);
    }
    if (rem > N) {
        const v0 = Ops.load(p);
        min0 = @min(min0, v0);
        max0 = @max(max0, v0);
        if (rem > 2 * N) {
            const v1 = Ops.load(p + N);
            min1 = @min(min1, v1);
            max1 = @max(max1, v1);
        }
    }
    if (rem != 0) {
        const v2 = Ops.load(ptr + len - N);
        min2 = @min(min2, v2);
        max2 = @max(max2, v2);
    }
    Ops.finish(@min(@min(min0, min1), min2), @max(@max(max0, max1), max2), min_out, max_out);
}
