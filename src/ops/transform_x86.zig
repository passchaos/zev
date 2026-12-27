//! Public x86-64 SSE2/AVX2 slice transform façade (`z.map` / `z.zip`), L1-resident
//! unrolled loops, and 64B-stride L2/L3 streaming engines.
const std = @import("std");
const builtin = @import("builtin");
const blocks = @import("../block.zig");
const short = @import("transform_short_x86.zig");

const loadVec = short.loadVec;
const storeVec = short.storeVec;

const has_sse2 = (builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse2)) or
    (builtin.cpu.arch == .aarch64 and builtin.cpu.arch.endian() == .little and
    builtin.zig_backend == .stage2_llvm and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon));

const has_avx2 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
    std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    const bytes = lanes * @sizeOf(T);
    if (has_avx2 and bytes == 32) return true;
    if (!has_avx2 and has_sse2 and (bytes == 16 or (builtin.cpu.arch == .aarch64 and bytes == 32))) return true;
    return false;
}

inline fn mapStep4(comptime D: type, sp: [*]const D.T, dp: [*]D.T, comptime base: usize, comptime transform: anytype) void {
    const N = D.N;
    if (comptime D.N * @sizeOf(D.T) == 32) {
        const r0 = transform(D, loadVec(D, sp, base + 0 * N));
        const r1 = transform(D, loadVec(D, sp, base + 1 * N));
        const r2 = transform(D, loadVec(D, sp, base + 2 * N));
        const r3 = transform(D, loadVec(D, sp, base + 3 * N));
        storeVec(D, dp, base + 0 * N, r0);
        storeVec(D, dp, base + 1 * N, r1);
        storeVec(D, dp, base + 2 * N, r2);
        storeVec(D, dp, base + 3 * N, r3);
    } else {
        // On SSE2, callbacks like fma/roundTiesEven may lower to scalar helper calls;
        // storing each non-overlapping vector immediately avoids XMM register spills.
        inline for (0..4) |k| {
            storeVec(D, dp, base + k * N, transform(D, loadVec(D, sp, base + k * N)));
        }
    }
}

inline fn zipStep4(comptime D: type, ap: [*]const D.T, bp: [*]const D.T, dp: [*]D.T, comptime base: usize, comptime transform: anytype) void {
    const N = D.N;
    if (comptime D.N * @sizeOf(D.T) == 32) {
        const r0 = transform(D, loadVec(D, ap, base + 0 * N), loadVec(D, bp, base + 0 * N));
        const r1 = transform(D, loadVec(D, ap, base + 1 * N), loadVec(D, bp, base + 1 * N));
        const r2 = transform(D, loadVec(D, ap, base + 2 * N), loadVec(D, bp, base + 2 * N));
        const r3 = transform(D, loadVec(D, ap, base + 3 * N), loadVec(D, bp, base + 3 * N));
        storeVec(D, dp, base + 0 * N, r0);
        storeVec(D, dp, base + 1 * N, r1);
        storeVec(D, dp, base + 2 * N, r2);
        storeVec(D, dp, base + 3 * N, r3);
    } else {
        inline for (0..4) |k| {
            storeVec(D, dp, base + k * N, transform(D, loadVec(D, ap, base + k * N), loadVec(D, bp, base + k * N)));
        }
    }
}

// 64B (1 cache line) stride streaming loop for L2/L3-bound arrays keeps the hot
// L1-resident function compact while maximizing hardware L1D stride prefetching.
noinline fn mapStream(
    comptime T: type,
    src: [*]const T,
    dst: [*]T,
    len: usize,
    comptime transform: anytype,
) void {
    const D = blocks.Block(T, .native);
    const N = D.N;
    const tail = len & (N - 1);
    const safe_end = (len - tail) - (if (tail >= 2) N else 0);

    var sp = src;
    var dp = dst;
    const limit = sp + (safe_end - 2 * N);
    while (true) {
        const r0 = transform(D, loadVec(D, sp, 0));
        const r1 = transform(D, loadVec(D, sp, N));
        storeVec(D, dp, 0, r0);
        storeVec(D, dp, N, r1);
        sp += 2 * N;
        dp += 2 * N;
        if (@intFromPtr(sp) > @intFromPtr(limit)) break;
    }
    if ((safe_end & (2 * N - 1)) != 0) {
        storeVec(D, dp, 0, transform(D, loadVec(D, sp, 0)));
        sp += N;
        dp += N;
    }
    if (tail == 0) return;
    if (tail == 1) {
        const S = blocks.Block(T, .{ .fixed = 1 });
        dp[0] = transform(S, S.splat(sp[0]))[0];
        return;
    }
    const r0 = transform(D, loadVec(D, sp, 0));
    const r1 = transform(D, loadVec(D, sp + tail, 0));
    storeVec(D, dp, 0, r0);
    storeVec(D, dp + tail, 0, r1);
}

noinline fn zipStream(
    comptime T: type,
    a: [*]const T,
    b: [*]const T,
    dst: [*]T,
    len: usize,
    comptime transform: anytype,
) void {
    const D = blocks.Block(T, .native);
    const N = D.N;
    const tail = len & (N - 1);
    const safe_end = (len - tail) - (if (tail >= 2) N else 0);

    var ap = a;
    var bp = b;
    var dp = dst;
    const limit = ap + (safe_end - 2 * N);
    while (true) {
        const r0 = transform(D, loadVec(D, ap, 0), loadVec(D, bp, 0));
        const r1 = transform(D, loadVec(D, ap, N), loadVec(D, bp, N));
        storeVec(D, dp, 0, r0);
        storeVec(D, dp, N, r1);
        ap += 2 * N;
        bp += 2 * N;
        dp += 2 * N;
        if (@intFromPtr(ap) > @intFromPtr(limit)) break;
    }
    if ((safe_end & (2 * N - 1)) != 0) {
        storeVec(D, dp, 0, transform(D, loadVec(D, ap, 0), loadVec(D, bp, 0)));
        ap += N;
        bp += N;
        dp += N;
    }
    if (tail == 0) return;
    if (tail == 1) {
        const S = blocks.Block(T, .{ .fixed = 1 });
        dp[0] = transform(S, S.splat(ap[0]), S.splat(bp[0]))[0];
        return;
    }
    const r0 = transform(D, loadVec(D, ap, 0), loadVec(D, bp, 0));
    const r1 = transform(D, loadVec(D, ap + tail, 0), loadVec(D, bp + tail, 0));
    storeVec(D, dp, 0, r0);
    storeVec(D, dp + tail, 0, r1);
}

pub inline fn map(comptime T: type, src: []const T, dst: []T, comptime transform: anytype) void {
    const D = blocks.Block(T, .native);
    const N = D.N;
    const vec_bytes = N * @sizeOf(T);
    const len = src.len;
    if (len < N) {
        short.mapShort(T, vec_bytes, src.ptr, dst.ptr, len, transform);
        return;
    }
    if (len <= 2 * N) {
        const r0 = transform(D, loadVec(D, src.ptr, 0));
        if (len == N) {
            storeVec(D, dst.ptr, 0, r0);
            return;
        }
        if (len == N + 1) {
            const S = blocks.Block(T, .{ .fixed = 1 });
            storeVec(D, dst.ptr, 0, r0);
            dst.ptr[N] = transform(S, S.splat(src.ptr[N]))[0];
            return;
        }
        const last = len - N;
        const r1 = transform(D, loadVec(D, src.ptr + last, 0));
        storeVec(D, dst.ptr, 0, r0);
        storeVec(D, dst.ptr + last, 0, r1);
        return;
    }
    if (comptime vec_bytes == 32) {
        const stream_thresh: usize = if (src.ptr == dst.ptr) 65536 / @sizeOf(T) else 32768 / @sizeOf(T);
        if (len >= stream_thresh) {
            mapStream(T, src.ptr, dst.ptr, len, transform);
            return;
        }
    }

    const tail = len & (N - 1);
    const safe_end = (len - tail) - (if (tail >= 2) N else 0);
    const unroll: usize = if (vec_bytes == 32) 8 else 4;

    var sp = src.ptr;
    var dp = dst.ptr;
    var rem = safe_end;

    if (rem >= unroll * N) {
        const limit = sp + (rem - unroll * N);
        while (true) {
            mapStep4(D, sp, dp, 0, transform);
            if (comptime unroll == 8) mapStep4(D, sp, dp, 4 * N, transform);
            sp += unroll * N;
            dp += unroll * N;
            if (@intFromPtr(sp) > @intFromPtr(limit)) break;
        }
        rem &= unroll * N - 1;
    }
    if (rem != 0) {
        if (comptime unroll == 8) {
            if (rem >= 4 * N) {
                mapStep4(D, sp, dp, 0, transform);
                sp += 4 * N;
                dp += 4 * N;
                rem -= 4 * N;
            }
        }
        if (rem >= 2 * N) {
            const r0 = transform(D, loadVec(D, sp, 0));
            const r1 = transform(D, loadVec(D, sp, N));
            storeVec(D, dp, 0, r0);
            storeVec(D, dp, N, r1);
            sp += 2 * N;
            dp += 2 * N;
            rem -= 2 * N;
        }
        if (rem != 0) {
            storeVec(D, dp, 0, transform(D, loadVec(D, sp, 0)));
            sp += N;
            dp += N;
        }
    }

    if (tail == 0) return;
    if (tail == 1) {
        const S = blocks.Block(T, .{ .fixed = 1 });
        dp[0] = transform(S, S.splat(sp[0]))[0];
        return;
    }
    const r0 = transform(D, loadVec(D, sp, 0));
    const r1 = transform(D, loadVec(D, sp + tail, 0));
    storeVec(D, dp, 0, r0);
    storeVec(D, dp + tail, 0, r1);
}

pub inline fn zip(comptime T: type, a: []const T, b: []const T, dst: []T, comptime transform: anytype) void {
    const D = blocks.Block(T, .native);
    const N = D.N;
    const vec_bytes = N * @sizeOf(T);
    const len = a.len;
    if (len < N) {
        short.zipShort(T, vec_bytes, a.ptr, b.ptr, dst.ptr, len, transform);
        return;
    }
    if (len <= 2 * N) {
        const r0 = transform(D, loadVec(D, a.ptr, 0), loadVec(D, b.ptr, 0));
        if (len == N) {
            storeVec(D, dst.ptr, 0, r0);
            return;
        }
        if (len == N + 1) {
            const S = blocks.Block(T, .{ .fixed = 1 });
            storeVec(D, dst.ptr, 0, r0);
            dst.ptr[N] = transform(S, S.splat(a.ptr[N]), S.splat(b.ptr[N]))[0];
            return;
        }
        const last = len - N;
        const r1 = transform(D, loadVec(D, a.ptr + last, 0), loadVec(D, b.ptr + last, 0));
        storeVec(D, dst.ptr, 0, r0);
        storeVec(D, dst.ptr + last, 0, r1);
        return;
    }
    if (comptime vec_bytes == 32) {
        const stream_thresh = 16384 / @sizeOf(T);
        if (len >= stream_thresh) {
            zipStream(T, a.ptr, b.ptr, dst.ptr, len, transform);
            return;
        }
    }

    const tail = len & (N - 1);
    const safe_end = (len - tail) - (if (tail >= 2) N else 0);

    var ap = a.ptr;
    var bp = b.ptr;
    var dp = dst.ptr;
    var rem = safe_end;

    if (rem >= 4 * N) {
        const limit = ap + (rem - 4 * N);
        while (true) {
            zipStep4(D, ap, bp, dp, 0, transform);
            ap += 4 * N;
            bp += 4 * N;
            dp += 4 * N;
            if (@intFromPtr(ap) > @intFromPtr(limit)) break;
        }
        rem &= 4 * N - 1;
    }
    if (rem != 0) {
        if (rem >= 2 * N) {
            const r0 = transform(D, loadVec(D, ap, 0), loadVec(D, bp, 0));
            const r1 = transform(D, loadVec(D, ap, N), loadVec(D, bp, N));
            storeVec(D, dp, 0, r0);
            storeVec(D, dp, N, r1);
            ap += 2 * N;
            bp += 2 * N;
            dp += 2 * N;
            rem -= 2 * N;
        }
        if (rem != 0) {
            storeVec(D, dp, 0, transform(D, loadVec(D, ap, 0), loadVec(D, bp, 0)));
            ap += N;
            bp += N;
            dp += N;
        }
    }

    if (tail == 0) return;
    if (tail == 1) {
        const S = blocks.Block(T, .{ .fixed = 1 });
        dp[0] = transform(S, S.splat(ap[0]), S.splat(bp[0]))[0];
        return;
    }
    const r0 = transform(D, loadVec(D, ap, 0), loadVec(D, bp, 0));
    const r1 = transform(D, loadVec(D, ap + tail, 0), loadVec(D, bp + tail, 0));
    storeVec(D, dp, 0, r0);
    storeVec(D, dp + tail, 0, r1);
}
