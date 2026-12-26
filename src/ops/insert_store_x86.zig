//! Exact N+1 memory storeWithInsert writers for x86-64 (SSE2 / SSSE3 / AVX2).
const std = @import("std");
const avx2 = @import("../intrinsics/x86_avx2.zig");
const compact = @import("compact_x86.zig");
const tbl = @import("insert_tables_x86.zig");

const has_sse2 = tbl.has_sse2;
const has_ssse3 = tbl.has_ssse3;
const has_avx2 = tbl.has_avx2;
const Bytes = tbl.Bytes;

pub fn supportsStore(comptime T: type, comptime n: usize) bool {
    if (!has_sse2 or n < 2) return false;
    const vec_bytes = n * @sizeOf(T);
    if (vec_bytes > 64) return false;
    if (n == 2) return true;
    return has_ssse3 and vec_bytes >= 8;
}

inline fn shuffleBytes32(value: Bytes, control: Bytes) Bytes {
    if (comptime has_avx2) return avx2.shuffleBytes(value, control);
    return std.simd.join(
        avx2.shuffleBytes128(std.simd.extract(value, 0, 16), std.simd.extract(control, 0, 16)),
        avx2.shuffleBytes128(std.simd.extract(value, 16, 16), std.simd.extract(control, 16, 16)),
    );
}

inline fn storeBytes(comptime n: usize, out: *[n + 1]u8, input: @Vector(n, u8), position: usize, byte: u8) void {
    if (n <= 16) {
        // If the caller selects either end, the whole block stays contiguous.
        // Query the proof at compile time so arbitrary positions pay no branch.
        const endpoint = (position & (n - 1)) == 0;
        if (@extern(*const fn (bool) callconv(.c) bool, .{ .name = "llvm.is.constant.i1" })(endpoint) and endpoint) {
            const start: usize = @intFromBool(position == 0);
            out[start..][0..n].* = input;
            out[position] = byte;
            return;
        }
        out[1..][0..n].* = input;
        out[0..n].* = compact.shuffleBytes(n, input, tbl.ControlTable(u8, n).rows[position]);
        out[position] = byte;
        return;
    }
    if (comptime !has_avx2) {
        const offset: usize = @intFromBool(position < 16);
        out[1 - offset ..][0..32].* = input;
        out[offset..][0..32].* = shuffleBytes32(input, tbl.HalfStoreTable32U8().rows[position]);
        out[position] = byte;
        return;
    }
    const at_end = position == n;
    if (@extern(*const fn (bool) callconv(.c) bool, .{ .name = "llvm.is.constant.i1" })(at_end) and at_end) {
        out[0..n].* = input;
        out[n] = byte;
        return;
    }
    const literal = @extern(*const fn (u8) callconv(.c) bool, .{ .name = "llvm.is.constant.i8" })(byte);
    if (literal and position == 0) {
        out[0] = byte;
        out[1..33].* = input;
        return;
    }
    if (literal and byte != 0) {
        if (position == n) {
            out[0..n].* = input;
            out[n] = byte;
            return;
        }
        out[1..33].* = input;
        const lo = std.simd.extract(input, 0, 16);
        if (position < 16) {
            out[0..16].* = tbl.insert16Ssse3(u8, 16, lo, @intCast(position), byte);
        } else {
            out[0..16].* = lo;
            const hi = std.simd.extract(input, 16, 16);
            out[16..32].* = tbl.insert16Ssse3(u8, 16, hi, @intCast(position - 16), byte);
        }
        return;
    }
    const offset: usize = @intFromBool(position < 16);
    out[1 - offset ..][0..32].* = input;
    out[offset..][0..32].* = compact.shuffleBytes(32, input, tbl.HalfStoreTable32U8().rows[position]);
    if (!literal or position == n) out[position] = byte;
}

pub inline fn store(comptime T: type, comptime n: usize, out: *[n + 1]T, value: @Vector(n, T), position: usize, inserted: T) void {
    const elem_size = @sizeOf(T);
    const vec_bytes = n * elem_size;

    // 2-lane vectors (any element type, any SSE2+ target): 3 non-overlapping scalar stores + 1 hole store.
    if (comptime n == 2) {
        const v0 = value[0];
        const v1 = value[1];
        out[0] = v0;
        out[1] = if (position < 2) v0 else v1;
        out[2] = v1;
        out[position] = inserted;
        return;
    }

    // 64-byte vectors: write the unaffected 32B half and delegate the active 32B half.
    if (comptime vec_bytes == 64) {
        const half = n / 2;
        const lo = std.simd.extract(value, 0, half);
        const hi = std.simd.extract(value, half, half);
        if (position < half) {
            out[half + 1 ..][0..half].* = hi;
            store(T, half, out[0 .. half + 1], lo, position, inserted);
        } else {
            out[0..half].* = lo;
            store(T, half, out[half .. n + 1], hi, position - half, inserted);
        }
        return;
    }

    if (comptime (T == u8 or T == i8)) {
        storeBytes(n, @ptrCast(out), @bitCast(value), position, @bitCast(inserted));
        return;
    }

    // 8-byte and 16-byte vectors on SSSE3/AVX2 (u16x4, i16x4, u16x8, i16x8, u32x4, i32x4, f32x4):
    // Store 1 at out[0..n], Store 2 at out[1..n+1] via PSHUFB, Store 3 at out[position].
    if (comptime vec_bytes <= 16) {
        out[0..n].* = value;
        out[1..][0..n].* = @bitCast(compact.shuffleBytes(vec_bytes, @bitCast(value), tbl.ShortStoreTable(T, n).rows[position]));
        out[position] = inserted;
        return;
    }

    // 32-byte vectors of 32/64-bit elements on AVX2 (u32x8, i32x8, f32x8, u64x4, i64x4, f64x4):
    // Store 1 at out[0..n], Store 2 at out[1..n+1] via VPERMD, Store 3 at out[position].
    if (comptime has_avx2 and elem_size >= 4) {
        out[0..n].* = value;
        out[1..][0..n].* = @bitCast(avx2.permuteDwords(@bitCast(value), tbl.DwordStoreTable(T, n).rows[position]));
        out[position] = inserted;
        return;
    }

    // 32-byte vectors of 16-bit elements on AVX2 (u16x16, i16x16) and 32-byte vectors on SSSE3:
    // Fixed-offset in-lane PSHUFB at out[1..n+1] plus scalar patch at the 128-bit boundary out[n/2].
    const mid: T = if (position > n / 2) value[n / 2] else value[n / 2 - 1];
    out[0] = value[0];
    out[1..][0..n].* = @bitCast(shuffleBytes32(@bitCast(value), tbl.FullStoreTable32(T, n).rows[position]));
    out[n / 2] = mid;
    out[position] = inserted;
}
