const std = @import("std");
const builtin = @import("builtin");
const tail_ops = @import("../ops/tail_aarch64.zig");

const is_aarch64 = builtin.cpu.arch == .aarch64 and builtin.cpu.arch.endian() == .little and builtin.zig_backend == .stage2_llvm;
const has_neon = is_aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);

const Bytes16 = @Vector(16, u8);

pub fn supported(comptime T: type, comptime N: usize) bool {
    const vec_bytes = N * @sizeOf(T);
    return has_neon and N >= 2 and vec_bytes <= 64;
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

inline fn unzipRows128(comptime T: type, comptime rows: usize, values: [rows]@Vector(16 / @sizeOf(T), T)) [rows]@Vector(16 / @sizeOf(T), T) {
    const N16 = 16 / @sizeOf(T);
    const D = @import("../block.zig").Block(T, .{ .fixed = N16 });
    if (comptime rows == 1) return values;
    var even: [rows / 2]D.V = undefined;
    var odd: [rows / 2]D.V = undefined;
    inline for (0..rows / 2) |i| {
        even[i] = D.deinterleaveEven(values[i * 2], values[i * 2 + 1]);
        odd[i] = D.deinterleaveOdd(values[i * 2], values[i * 2 + 1]);
    }
    const left = unzipRows128(T, rows / 2, even);
    const right = unzipRows128(T, rows / 2, odd);
    var result: [rows]D.V = undefined;
    inline for (0..rows / 2) |i| {
        result[i * 2] = left[i];
        result[i * 2 + 1] = right[i];
    }
    return result;
}

inline fn zipRows128(comptime T: type, comptime rows: usize, values: [rows]@Vector(16 / @sizeOf(T), T)) [rows]@Vector(16 / @sizeOf(T), T) {
    const N16 = 16 / @sizeOf(T);
    const D = @import("../block.zig").Block(T, .{ .fixed = N16 });
    if (comptime rows == 1) return values;
    var even: [rows / 2]D.V = undefined;
    var odd: [rows / 2]D.V = undefined;
    inline for (0..rows / 2) |i| {
        even[i] = values[i * 2];
        odd[i] = values[i * 2 + 1];
    }
    const left = zipRows128(T, rows / 2, even);
    const right = zipRows128(T, rows / 2, odd);
    var result: [rows]D.V = undefined;
    inline for (0..rows / 2) |i| {
        result[i * 2] = D.interleaveLow(left[i], right[i]);
        result[i * 2 + 1] = D.interleaveHigh(left[i], right[i]);
    }
    return result;
}

inline fn tbl3(r0: Bytes16, r1: Bytes16, r2: Bytes16, idx: Bytes16) Bytes16 {
    return @extern(*const fn (Bytes16, Bytes16, Bytes16, Bytes16) callconv(.c) Bytes16, .{ .name = "llvm.aarch64.neon.tbl3.v16i8" })(r0, r1, r2, idx);
}

inline fn unpack3_128(comptime T: type, rows: [3]Bytes16) [3]@Vector(16 / @sizeOf(T), T) {
    const elem_size = @sizeOf(T);
    const N16 = 16 / elem_size;
    var result: [3]@Vector(N16, T) = undefined;
    inline for (0..3) |c| {
        const idx: Bytes16 = comptime blk: {
            var m: [16]u8 = undefined;
            for (&m, 0..) |*slot, b| {
                const lane = b / elem_size;
                const byte_in_elem = b % elem_size;
                slot.* = @intCast((lane * 3 + c) * elem_size + byte_in_elem);
            }
            break :blk m;
        };
        result[c] = @bitCast(tbl3(rows[0], rows[1], rows[2], idx));
    }
    return result;
}

inline fn pack3_128(comptime T: type, values: [3]@Vector(16 / @sizeOf(T), T)) [3]Bytes16 {
    const elem_size = @sizeOf(T);
    const b0: Bytes16 = @bitCast(values[0]);
    const b1: Bytes16 = @bitCast(values[1]);
    const b2: Bytes16 = @bitCast(values[2]);
    var rows: [3]Bytes16 = undefined;
    inline for (0..3) |r| {
        const idx: Bytes16 = comptime blk: {
            var m: [16]u8 = undefined;
            for (&m, 0..) |*slot, b| {
                const out_elem = (r * 16 + b) / elem_size;
                const byte_in_elem = b % elem_size;
                const ch = out_elem % 3;
                const lane = out_elem / 3;
                slot.* = @intCast(ch * 16 + lane * elem_size + byte_in_elem);
            }
            break :blk m;
        };
        rows[r] = tbl3(b0, b1, b2, idx);
    }
    return rows;
}

inline fn unpackNative128(comptime T: type, comptime channels: usize, rows: [channels]Bytes16) [channels]@Vector(16 / @sizeOf(T), T) {
    if (comptime channels == 3) return unpack3_128(T, rows);
    return unzipRows128(T, channels, @bitCast(rows));
}

inline fn packNative128(comptime T: type, comptime channels: usize, values: [channels]@Vector(16 / @sizeOf(T), T)) [channels]Bytes16 {
    if (comptime channels == 3) return pack3_128(T, values);
    return @bitCast(zipRows128(T, channels, values));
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

    if (comptime N == 2) {
        var result: [channels]V = undefined;
        inline for (0..channels) |c| result[c] = .{ src[c], fill[c] };
        return result;
    }

    if (comptime vec_bytes > 16) {
        return loadTailWide(T, N, channels, src, frames, fill);
    }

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

noinline fn loadTailWide(
    comptime T: type,
    comptime N: usize,
    comptime channels: usize,
    src: [*]const T,
    frames: usize,
    fill: [channels]T,
) [channels]@Vector(N, T) {
    const V = @Vector(N, T);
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

    if (comptime N == 2) {
        inline for (0..channels) |c| dst[c] = values[c][0];
        return;
    }

    if (comptime vec_bytes > 16) {
        storeTailWide(T, N, channels, dst, frames, values);
        return;
    }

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

noinline fn storeTailWide(
    comptime T: type,
    comptime N: usize,
    comptime channels: usize,
    dst: [*]T,
    frames: usize,
    values: [channels]@Vector(N, T),
) void {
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
}
