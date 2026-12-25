const std = @import("std");
const builtin = @import("builtin");
const tail_ops = @import("../ops/tail_x86.zig");
const x86 = @import("x86.zig");
const x86_sse = @import("x86_sse.zig");
const x86_avx2 = @import("x86_avx2.zig");

const is_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const has_sse2 = is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
const has_ssse3 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3);
const has_sse4_1 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_1);
const has_avx2 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

const Bytes16 = @Vector(16, u8);
const Bytes32 = @Vector(32, u8);

pub fn supported(comptime T: type, comptime N: usize) bool {
    const vec_bytes = N * @sizeOf(T);
    return has_sse2 and N >= 2 and vec_bytes <= 64;
}

fn stepBytes(comptime elem_size: usize, comptime channels: usize, comptime vec_bytes: usize) usize {
    const frame_bytes = elem_size * channels;
    const lsb = frame_bytes & (~frame_bytes +% 1);
    return @min(vec_bytes, lsb);
}

inline fn readVec(comptime W: usize, p: [*]const u8) @Vector(W, u8) {
    return @as(*align(1) const @Vector(W, u8), @ptrCast(p)).*;
}

inline fn writeVec(comptime W: usize, p: [*]u8, v: @Vector(W, u8)) void {
    @as(*align(1) @Vector(W, u8), @ptrCast(p)).* = v;
}

inline fn fillLoadedRows(
    comptime W: usize,
    comptime channels: usize,
    comptime max_full: usize,
    comptime r: usize,
    src: [*]const u8,
    full_count: usize,
    partial: @Vector(W, u8),
    rows: *[channels]@Vector(W, u8),
) void {
    if (comptime r == max_full) {
        if (comptime r < channels) rows[r] = partial;
        return;
    }
    if (full_count == r) {
        rows[r] = partial;
        return;
    }
    rows[r] = readVec(W, src + r * W);
    fillLoadedRows(W, channels, max_full, r + 1, src, full_count, partial, rows);
}

inline fn loadPackedRows(
    comptime W: usize,
    comptime channels: usize,
    comptime step: usize,
    comptime max_full: usize,
    src: [*]const u8,
    total_bytes: usize,
) [channels]@Vector(W, u8) {
    const Vec = @Vector(W, u8);
    const shift = comptime std.math.log2_int(usize, W);
    const full_count = total_bytes >> shift;
    const rem = total_bytes & (W - 1);
    const partial: Vec = if (comptime step < W) blk: {
        if (rem == 0) break :blk @splat(0);
        const tail_ptr = src + (total_bytes & ~@as(usize, W - 1));
        break :blk tail_ops.loadZeroBytes(W, step, tail_ptr, rem);
    } else @splat(0);

    var rows: [channels]Vec = @splat(@splat(0));
    fillLoadedRows(W, channels, max_full, 0, src, full_count, partial, &rows);
    return rows;
}

inline fn storePackedRows(
    comptime W: usize,
    comptime channels: usize,
    comptime step: usize,
    comptime max_full: usize,
    dst: [*]u8,
    total_bytes: usize,
    rows: [channels]@Vector(W, u8),
) void {
    const Vec = @Vector(W, u8);
    var tail_row: Vec = rows[0];
    var tail_ptr = dst;
    var rem = total_bytes;
    inline for (0..max_full) |r| {
        if (rem >= W) {
            writeVec(W, tail_ptr, rows[r]);
            tail_ptr += W;
            rem -= W;
            if (comptime r + 1 < channels) tail_row = rows[r + 1];
        } else break;
    }
    if (comptime step < W) {
        if (rem != 0) tail_ops.storeBytes(W, step, tail_ptr, rem, tail_row);
    }
}

inline fn blendWithFill(
    comptime T: type,
    comptime N: usize,
    unpacked: @Vector(N, T),
    fill: T,
    mask_bytes: @Vector(N * @sizeOf(T), u8),
) @Vector(N, T) {
    const B = @Vector(N * @sizeOf(T), u8);
    const val_bytes: B = @bitCast(unpacked);
    const fill_bytes: B = @bitCast(@as(@Vector(N, T), @splat(fill)));
    return @bitCast((val_bytes & mask_bytes) | (fill_bytes & ~mask_bytes));
}

inline fn unpackNative128(comptime T: type, comptime channels: usize, rows: [channels]Bytes16) [channels]@Vector(16 / @sizeOf(T), T) {
    if (comptime channels == 3 and @sizeOf(T) == 1) return @bitCast(x86.unpack3x16(rows));
    if (comptime channels == 3 and @sizeOf(T) == 2) return @bitCast(x86.unpack3x8Words(rows));
    return x86_sse.unpack128(T, channels, @bitCast(rows));
}

inline fn packNative128(comptime T: type, comptime channels: usize, values: [channels]@Vector(16 / @sizeOf(T), T)) [channels]Bytes16 {
    if (comptime channels == 3 and @sizeOf(T) == 1) return x86.pack3x16(@bitCast(values));
    if (comptime channels == 3 and @sizeOf(T) == 2) return x86.pack3x8Words(@bitCast(values));
    return @bitCast(x86_sse.pack128(T, channels, values));
}

inline fn unpackNative256(comptime T: type, comptime channels: usize, rows: [channels]Bytes32) [channels]@Vector(32 / @sizeOf(T), T) {
    if (comptime channels == 3 and @sizeOf(T) == 1) return @bitCast(x86.unpack3x32(rows));
    if (comptime channels == 3 and @sizeOf(T) == 2) return @bitCast(x86.unpack3x16Words(rows));
    return x86_avx2.unpack256(T, channels, rows);
}

inline fn packNative256(comptime T: type, comptime channels: usize, values: [channels]@Vector(32 / @sizeOf(T), T)) [channels]Bytes32 {
    if (comptime channels == 3 and @sizeOf(T) == 1) return x86.pack3x32(@bitCast(values));
    if (comptime channels == 3 and @sizeOf(T) == 2) return x86.pack3x16Words(@bitCast(values));
    return x86_avx2.pack256(T, channels, values);
}

inline fn widenTo16(comptime T: type, comptime N: usize, value: @Vector(N, T)) @Vector(16 / @sizeOf(T), T) {
    const N16 = 16 / @sizeOf(T);
    const mask = comptime blk: {
        var m: [N16]i32 = undefined;
        for (&m, 0..) |*slot, i| slot.* = if (i < N) @intCast(i) else ~@as(i32, 0);
        break :blk m;
    };
    return @shuffle(T, value, @as(@Vector(N, T), @splat(std.mem.zeroes(T))), mask);
}

inline fn extractLow(comptime T: type, comptime N_in: usize, comptime N_out: usize, value: @Vector(N_in, T)) @Vector(N_out, T) {
    const mask = comptime blk: {
        var m: [N_out]i32 = undefined;
        for (&m, 0..) |*slot, i| slot.* = @intCast(i);
        break :blk m;
    };
    return @shuffle(T, value, undefined, mask);
}

inline fn extractHigh(comptime T: type, comptime N_in: usize, comptime N_out: usize, value: @Vector(N_in, T)) @Vector(N_out, T) {
    const mask = comptime blk: {
        var m: [N_out]i32 = undefined;
        for (&m, 0..) |*slot, i| slot.* = @intCast(N_out + i);
        break :blk m;
    };
    return @shuffle(T, value, undefined, mask);
}

inline fn joinHalves(comptime T: type, comptime HalfN: usize, lo: @Vector(HalfN, T), hi: @Vector(HalfN, T)) @Vector(HalfN * 2, T) {
    const mask = comptime blk: {
        var m: [HalfN * 2]i32 = undefined;
        for (&m, 0..) |*slot, i| slot.* = if (i < HalfN) @intCast(i) else ~@as(i32, @intCast(i - HalfN));
        break :blk m;
    };
    return @shuffle(T, lo, hi, mask);
}

pub inline fn loadTailOr(
    comptime T: type,
    comptime N: usize,
    comptime channels: usize,
    src: [*]const T,
    frames: usize,
    fill: [channels]T,
) [channels]@Vector(N, T) {
    const V = @Vector(N, T);
    const elem_size = @sizeOf(T);
    const vec_bytes = N * elem_size;

    // N == 2 => frames is strictly 1.
    if (comptime N == 2) {
        var result: [channels]V = undefined;
        inline for (0..channels) |c| result[c] = .{ src[c], fill[c] };
        return result;
    }

    // Baseline SSE2 without SSSE3+SSE4.1 lacks hardware 3-channel byte/word shuffles.
    if (comptime channels == 3 and elem_size <= 2 and !(has_ssse3 and has_sse4_1)) {
        var planes: [3][N]T = undefined;
        inline for (0..3) |c| planes[c] = @splat(fill[c]);
        for (0..frames) |i| {
            planes[0][i] = src[i * 3 + 0];
            planes[1][i] = src[i * 3 + 1];
            planes[2][i] = src[i * 3 + 2];
        }
        return .{ planes[0], planes[1], planes[2] };
    }

    // 4-lane 32/64-bit vectors: frames in {1, 2, 3} decomposes into
    // a 128-bit 2-frame Half + a 1-frame pair without 256-bit vperm2i128 or prefix_masks.
    if (comptime N == 4 and elem_size >= 4) {
        const Half = @import("../block.zig").Block(T, .{ .fixed = 2 });
        var lo: [channels]Half.V = undefined;
        var hi: [channels]Half.V = undefined;
        inline for (0..channels) |c| hi[c] = .{ fill[c], fill[c] };
        if (frames >= 2) {
            @branchHint(.likely);
            lo = Half.loadInterleaved(channels, src[0 .. 2 * channels]);
            if (frames > 2) {
                inline for (0..channels) |c| hi[c] = .{ src[2 * channels + c], fill[c] };
            }
        } else {
            inline for (0..channels) |c| lo[c] = .{ src[c], fill[c] };
        }
        var result: [channels]V = undefined;
        inline for (0..channels) |c| result[c] = std.simd.join(lo[c], hi[c]);
        return result;
    }

    if (comptime N == 8 and elem_size == 4 and channels <= 4) {
        const Half = @import("../block.zig").Block(T, .{ .fixed = 4 });
        var lo: [channels]Half.V = undefined;
        var hi: [channels]Half.V = undefined;
        inline for (0..channels) |c| hi[c] = Half.splat(fill[c]);
        if (frames >= 4) {
            @branchHint(.likely);
            lo = Half.loadInterleaved(channels, src[0 .. 4 * channels]);
            if (frames > 4) {
                hi = loadTailOr(T, 4, channels, src + 4 * channels, frames - 4, fill);
            }
        } else {
            lo = loadTailOr(T, 4, channels, src, frames, fill);
        }
        var result: [channels]V = undefined;
        inline for (0..channels) |c| result[c] = std.simd.join(lo[c], hi[c]);
        return result;
    }

    const hw_bytes: usize = if (has_avx2) 32 else 16;

    // Wider than native hardware register (32B on SSE/v2, 64B on AVX2/SSE):
    if (comptime vec_bytes > hw_bytes) {
        const Half = @import("../block.zig").Block(T, .{ .fixed = N / 2 });
        var low: [channels]Half.V = undefined;
        var high: [channels]Half.V = undefined;
        const is_hi = frames >= Half.N;
        if (is_hi) low = Half.loadInterleaved(channels, src[0 .. Half.N * channels]);
        const tail_frames = if (is_hi) frames - Half.N else frames;
        if (tail_frames != 0) {
            const tail_src = if (is_hi) src + Half.N * channels else src;
            const tail_res = loadTailOr(T, Half.N, channels, tail_src, tail_frames, fill);
            if (is_hi) {
                high = tail_res;
            } else {
                low = tail_res;
                inline for (0..channels) |c| high[c] = Half.splat(fill[c]);
            }
        } else {
            inline for (0..channels) |c| high[c] = Half.splat(fill[c]);
        }
        var result: [channels]V = undefined;
        inline for (0..channels) |c| result[c] = joinHalves(T, Half.N, low[c], high[c]);
        return result;
    }

    // Native 256-bit AVX2 path (vec_bytes == 32).
    if (comptime vec_bytes == 32 and has_avx2) {
        const step = comptime stepBytes(elem_size, channels, 32);
        const max_full = comptime ((N - 1) * channels * elem_size) / 32;
        const rows = loadPackedRows(32, channels, step, max_full, @ptrCast(src), frames * (channels * elem_size));
        const unpacked = unpackNative256(T, channels, rows);
        const mask_bytes = tail_ops.activeBytes(32, frames * elem_size);
        var result: [channels]V = undefined;
        inline for (0..channels) |c| {
            result[c] = blendWithFill(T, N, unpacked[c], fill[c], mask_bytes);
        }
        return result;
    }

    // Native 128-bit path (vec_bytes == 16) and sub-128-bit blocks widened to 16B.
    const step = comptime stepBytes(elem_size, channels, 16);
    const max_full = comptime ((N - 1) * channels * elem_size) / 16;
    const rows = loadPackedRows(16, channels, step, max_full, @ptrCast(src), frames * (channels * elem_size));
    const unpacked16 = unpackNative128(T, channels, rows);
    const mask_bytes = tail_ops.activeBytes(vec_bytes, frames * elem_size);
    var result: [channels]V = undefined;
    inline for (0..channels) |c| {
        const plane: V = if (comptime vec_bytes == 16) unpacked16[c] else extractLow(T, 16 / elem_size, N, unpacked16[c]);
        result[c] = blendWithFill(T, N, plane, fill[c], mask_bytes);
    }
    return result;
}

pub inline fn storeTail(
    comptime T: type,
    comptime N: usize,
    comptime channels: usize,
    dst: [*]T,
    frames: usize,
    values: [channels]@Vector(N, T),
) void {
    const elem_size = @sizeOf(T);
    const vec_bytes = N * elem_size;

    // N == 2 => frames is strictly 1.
    if (comptime N == 2) {
        inline for (0..channels) |c| dst[c] = values[c][0];
        return;
    }

    // Baseline SSE2 without SSSE3+SSE4.1 lacks hardware 3-channel byte/word shuffles.
    if (comptime channels == 3 and elem_size <= 2 and !(has_ssse3 and has_sse4_1)) {
        const planes: [3][N]T = .{ values[0], values[1], values[2] };
        for (0..frames) |i| {
            dst[i * 3 + 0] = planes[0][i];
            dst[i * 3 + 1] = planes[1][i];
            dst[i * 3 + 2] = planes[2][i];
        }
        return;
    }

    // 4-lane 32/64-bit vectors: frames in {1, 2, 3} decomposes into
    // a 128-bit 2-frame Half + 1 scalar frame without 256-bit vperm2i128 or partial-store branches.
    if (comptime N == 4 and elem_size >= 4) {
        const Half = @import("../block.zig").Block(T, .{ .fixed = 2 });
        if (frames >= 2) {
            @branchHint(.likely);
            var lo: [channels]Half.V = undefined;
            inline for (0..channels) |c| lo[c] = extractLow(T, 4, 2, values[c]);
            Half.storeInterleaved(channels, dst[0 .. 2 * channels], lo);
            if (frames > 2) {
                inline for (0..channels) |c| dst[2 * channels + c] = values[c][2];
            }
            return;
        }
        inline for (0..channels) |c| dst[c] = values[c][0];
        return;
    }

    if (comptime N == 8 and elem_size == 4 and channels <= 4) {
        const Half = @import("../block.zig").Block(T, .{ .fixed = 4 });
        var lo: [channels]Half.V = undefined;
        inline for (0..channels) |c| lo[c] = extractLow(T, 8, 4, values[c]);
        if (frames >= 4) {
            @branchHint(.likely);
            Half.storeInterleaved(channels, dst[0 .. 4 * channels], lo);
            if (frames > 4) {
                var hi: [channels]Half.V = undefined;
                inline for (0..channels) |c| hi[c] = extractHigh(T, 8, 4, values[c]);
                storeTail(T, 4, channels, dst + 4 * channels, frames - 4, hi);
            }
            return;
        }
        storeTail(T, 4, channels, dst, frames, lo);
        return;
    }

    const hw_bytes: usize = if (has_avx2) 32 else 16;

    // Wider than native hardware register (32B on SSE/v2, 64B on AVX2/SSE):
    if (comptime vec_bytes > hw_bytes) {
        const Half = @import("../block.zig").Block(T, .{ .fixed = N / 2 });
        var low: [channels]Half.V = undefined;
        var high: [channels]Half.V = undefined;
        inline for (0..channels) |c| {
            low[c] = extractLow(T, N, Half.N, values[c]);
            high[c] = extractHigh(T, N, Half.N, values[c]);
        }
        var tail_vals = low;
        var tail_dst = dst;
        var tail_frames = frames;
        if (frames >= Half.N) {
            Half.storeInterleaved(channels, dst[0 .. Half.N * channels], low);
            tail_frames = frames - Half.N;
            if (tail_frames == 0) return;
            tail_vals = high;
            tail_dst = dst + Half.N * channels;
        }
        storeTail(T, Half.N, channels, tail_dst, tail_frames, tail_vals);
        return;
    }

    // Native 256-bit AVX2 path (vec_bytes == 32).
    if (comptime vec_bytes == 32 and has_avx2) {
        const step = comptime stepBytes(elem_size, channels, 32);
        const max_full = comptime ((N - 1) * channels * elem_size) / 32;
        const rows = packNative256(T, channels, values);
        storePackedRows(32, channels, step, max_full, @ptrCast(dst), frames * (channels * elem_size), rows);
        return;
    }

    // Native 128-bit path (vec_bytes == 16) and sub-128-bit blocks widened to 16B.
    const N16 = 16 / elem_size;
    var widened: [channels]@Vector(N16, T) = undefined;
    inline for (0..channels) |c| {
        widened[c] = if (comptime vec_bytes == 16) values[c] else widenTo16(T, N, values[c]);
    }
    const step = comptime stepBytes(elem_size, channels, 16);
    const max_full = comptime ((N - 1) * channels * elem_size) / 16;
    const rows = packNative128(T, channels, widened);
    storePackedRows(16, channels, step, max_full, @ptrCast(dst), frames * (channels * elem_size), rows);
}
