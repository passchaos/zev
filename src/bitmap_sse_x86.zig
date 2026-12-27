//! Shared 128-bit SSSE3+POPCNT bitmap capability gate, non-BMI bit-scan
//! primitives, vectorized 16-byte slice fill, and run copy helpers.
const std = @import("std");
const builtin = @import("builtin");
const avx2 = @import("intrinsics/x86_avx2.zig");
const compact_sse = @import("ops/compact_sse_x86.zig");

pub const Bytes16 = @Vector(16, u8);
pub const shuffleBytes128 = if (builtin.cpu.arch == .aarch64) @import("intrinsics/aarch64.zig").tableLookup else avx2.shuffleBytes128;

pub fn supported(comptime T: type) bool {
    return compact_sse.supported(T, 16 / @sizeOf(T));
}

const x86_needs_bsf = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
    !std.Target.x86.featureSetHas(builtin.cpu.features, .bmi);

pub inline fn ctzNonZero32(bits: u32) usize {
    if (comptime x86_needs_bsf) {
        return asm ("bsfl %[bits], %[idx]"
            : [idx] "=r" (-> u32),
            : [bits] "r" (bits),
        );
    }
    return @ctz(bits);
}

pub inline fn ctzNonZero64(bits: u64) usize {
    if (comptime x86_needs_bsf) {
        return asm ("bsfq %[bits], %[idx]"
            : [idx] "=r" (-> u64),
            : [bits] "r" (bits),
        );
    }
    return @ctz(bits);
}

/// Vectorized 16-byte SSE2 slice fill for all element types.
pub inline fn fillSlice(comptime T: type, dst: []T, fill: T) void {
    const n = dst.len;
    if (comptime @sizeOf(T) == 1) {
        if (n > 64) return @memset(dst, fill);
    }
    const W = 16 / @sizeOf(T);
    const Vec16 = @Vector(W, T);
    const splat16: Vec16 = if (builtin.cpu.arch == .x86_64) asm (""
        : [out] "=x" (-> Vec16),
        : [in] "0" (@as(Vec16, @splat(fill))),
    ) else @splat(fill);
    if (n * @sizeOf(T) >= 256) {
        dst[0..W].* = splat16;
        var i: usize = (16 - (@intFromPtr(dst.ptr) & 15)) / @sizeOf(T);
        while (n - i >= 4 * W) : (i += 4 * W) {
            inline for (0..4) |k| dst[i + k * W ..][0..W].* = splat16;
        }
        while (n - i >= W) : (i += W) dst[i..][0..W].* = splat16;
        if (i < n) dst[n - W ..][0..W].* = splat16;
        return;
    }
    if (n >= W) {
        var i: usize = 0;
        while (n - i >= W) : (i += W) dst[i..][0..W].* = splat16;
        if (i < n) dst[n - W ..][0..W].* = splat16;
        return;
    }
    if (comptime @sizeOf(T) <= 4) {
        const Q = 8 / @sizeOf(T);
        if (n >= Q) {
            const splat8: @Vector(Q, T) = @splat(fill);
            dst[0..Q].* = splat8;
            dst[n - Q ..][0..Q].* = splat8;
            return;
        }
    }
    for (dst) |*slot| slot.* = fill;
}

pub inline fn copyRunForward(comptime T: type, dst: []T, src: []const T, in_place: bool) void {
    if (in_place and dst.ptr == src.ptr) return;
    const n = dst.len;
    const W = 16 / @sizeOf(T);
    if (n * @sizeOf(T) <= 512 and n >= W) {
        var i: usize = 0;
        while (n - i >= W) : (i += W) dst[i..][0..W].* = @as(@Vector(W, T), src[i..][0..W].*);
        if (comptime @sizeOf(T) == 1) {
            if (n - i >= 8) {
                dst[i..][0..8].* = @as(@Vector(8, T), src[i..][0..8].*);
                i += 8;
            }
        }
        while (i < n) : (i += 1) dst[i] = src[i];
        return;
    }
    if (!in_place or @intFromPtr(dst.ptr + n) <= @intFromPtr(src.ptr)) @memcpy(dst, src) else @memmove(dst, src);
}

pub inline fn copyRunBackward(comptime T: type, dst: []T, src: []const T, in_place: bool) void {
    const n = dst.len;
    const W = 16 / @sizeOf(T);
    if (n * @sizeOf(T) <= 1024 and n >= W and (n % W) == 0) {
        var i = n;
        while (i >= 4 * W) {
            i -= 4 * W;
            const v3: @Vector(W, T) = src[i + 3 * W ..][0..W].*;
            const v2: @Vector(W, T) = src[i + 2 * W ..][0..W].*;
            const v1: @Vector(W, T) = src[i + W ..][0..W].*;
            const v0: @Vector(W, T) = src[i..][0..W].*;
            dst[i + 3 * W ..][0..W].* = v3;
            dst[i + 2 * W ..][0..W].* = v2;
            dst[i + W ..][0..W].* = v1;
            dst[i..][0..W].* = v0;
        }
        while (i >= W) {
            i -= W;
            dst[i..][0..W].* = @as(@Vector(W, T), src[i..][0..W].*);
        }
        return;
    }
    if (!in_place or @intFromPtr(dst.ptr) >= @intFromPtr(src.ptr + n)) @memcpy(dst, src) else @memmove(dst, src);
}
