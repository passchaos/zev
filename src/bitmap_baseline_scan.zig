//! Pure SSE2 (x86-64 baseline) bitmap population, uniform-run scanning,
//! vectorized slice fill, and forward/backward run copy helpers.
const std = @import("std");
const bitmaps = @import("bitmap_window.zig");
const base = @import("ops/compact_baseline_x86.zig");

const Bytes16 = base.Bytes16;
const Qwords2 = base.Qwords2;

pub inline fn fillSlice(comptime T: type, dst: []T, fill: T) void {
    const n = dst.len;
    if (comptime @sizeOf(T) == 1) {
        if (n > 64) return @memset(dst, fill);
    }
    const W = 16 / @sizeOf(T);
    const Vec16 = @Vector(W, T);
    const splat16 = asm (""
        : [out] "=x" (-> Vec16),
        : [in] "0" (@as(Vec16, @splat(fill))),
    );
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

pub fn uniformEnd(bitmap: [*]const u8, first: usize, end: usize, byte: u8) usize {
    var next = first;
    const pat: Bytes16 = @splat(byte);
    while (end - next >= 64) {
        const a: Bytes16 = bitmap[next..][0..16].*;
        const b: Bytes16 = bitmap[next + 16 ..][0..16].*;
        const c: Bytes16 = bitmap[next + 32 ..][0..16].*;
        const d: Bytes16 = bitmap[next + 48 ..][0..16].*;
        const diff = (a ^ pat) | (b ^ pat) | (c ^ pat) | (d ^ pat);
        if (base.pmovmskb128(@select(u8, diff == @as(Bytes16, @splat(0)), @as(Bytes16, @splat(0xff)), @as(Bytes16, @splat(0)))) != 0xffff) break;
        next += 64;
    }
    const word = @as(u64, byte) * 0x0101_0101_0101_0101;
    while (end - next >= 8 and std.mem.readInt(u64, bitmap[next..][0..8], .little) == word) next += 8;
    while (next < end and bitmap[next] == byte) next += 1;
    return next;
}

pub fn uniformStart(bitmap: []const u8, lower: usize, end: usize, byte: u8) usize {
    var first = end;
    const pat: Bytes16 = @splat(byte);
    while (first - lower >= 64) {
        const a: Bytes16 = bitmap[first - 64 ..][0..16].*;
        const b: Bytes16 = bitmap[first - 48 ..][0..16].*;
        const c: Bytes16 = bitmap[first - 32 ..][0..16].*;
        const d: Bytes16 = bitmap[first - 16 ..][0..16].*;
        const diff = (a ^ pat) | (b ^ pat) | (c ^ pat) | (d ^ pat);
        if (base.pmovmskb128(@select(u8, diff == @as(Bytes16, @splat(0)), @as(Bytes16, @splat(0xff)), @as(Bytes16, @splat(0)))) != 0xffff) break;
        first -= 64;
    }
    const word = @as(u64, byte) * 0x0101_0101_0101_0101;
    while (first - lower >= 8 and std.mem.readInt(u64, bitmap[first - 8 ..][0..8], .little) == word) first -= 8;
    while (first > lower and bitmap[first - 1] == byte) first -= 1;
    return first;
}

inline fn nibCounts16(v: Bytes16) Bytes16 {
    const m55: Bytes16 = @splat(0x55);
    const m33: Bytes16 = @splat(0x33);
    const v1 = v -% ((v >> @splat(1)) & m55);
    return (v1 & m33) +% ((v1 >> @splat(2)) & m33);
}

pub fn popcountSlice(bytes: []const u8) usize {
    const m0f: Bytes16 = @splat(0x0f);
    const zero: Bytes16 = @splat(0);
    var acc: Qwords2 = .{ 0, 0 };
    var i: usize = 0;
    while (bytes.len - i >= 64) : (i += 64) {
        const p01 = nibCounts16(bytes[i..][0..16].*) +% nibCounts16(bytes[i + 16 ..][0..16].*);
        const p23 = nibCounts16(bytes[i + 32 ..][0..16].*) +% nibCounts16(bytes[i + 48 ..][0..16].*);
        const b01 = (p01 & m0f) +% ((p01 >> @splat(4)) & m0f);
        const b23 = (p23 & m0f) +% ((p23 >> @splat(4)) & m0f);
        acc +%= base.psadbw128(b01 +% b23, zero);
    }
    while (bytes.len - i >= 16) : (i += 16) {
        const p = nibCounts16(bytes[i..][0..16].*);
        const b = (p & m0f) +% ((p >> @splat(4)) & m0f);
        acc +%= base.psadbw128(b, zero);
    }
    var total: usize = @intCast(acc[0] + acc[1]);
    while (bytes.len - i >= 8) : (i += 8) total += @popCount(std.mem.readInt(u64, bytes[i..][0..8], .little));
    while (i < bytes.len) : (i += 1) total += base.pop8(bytes[i]);
    return total;
}

pub inline fn populationInline(window: bitmaps.Window) usize {
    const bitmap = window.bytes;
    const head = @as(u8, 0xff) << window.start;
    const tail = window.tailMask();
    if (bitmap.len == 1) return base.pop8(bitmap[0] & head & tail);
    if (bitmap.len == 2) return base.pop8(bitmap[0] & head) + base.pop8(bitmap[1] & tail);
    if (bitmap.len <= 9) return bitmaps.Window.countShort(bitmap, head, tail);
    return populationLarge(bitmap, head, tail);
}

noinline fn populationLarge(bitmap: []const u8, head: u8, tail: u8) usize {
    const last = bitmap.len - 1;
    const first_bits = bitmap[0] & head;
    const last_bits = bitmap[last] & tail;
    const interior = bitmap[1..last];
    if (interior.len >= 16) {
        if ((first_bits | last_bits) == 0 and std.mem.readInt(u64, interior[0..8], .little) == 0) {
            if (uniformEnd(interior.ptr, 8, interior.len, 0) == interior.len) return 0;
        } else if (first_bits == head and last_bits == tail and std.mem.readInt(u64, interior[0..8], .little) == std.math.maxInt(u64)) {
            if (uniformEnd(interior.ptr, 8, interior.len, 0xff) == interior.len) {
                return base.pop8(first_bits) + base.pop8(last_bits) + interior.len * 8;
            }
        }
    }
    return base.pop8(first_bits) + base.pop8(last_bits) + popcountSlice(interior);
}

pub noinline fn matchesPopulationLarge(bitmap: []const u8, start: u3, end: u3, expected: usize, len: usize) bool {
    const head = @as(u8, 0xff) << start;
    const tail = if (end == 0) 0xff else (@as(u8, 1) << end) - 1;
    const last = bitmap.len - 1;
    const first_bits = bitmap[0] & head;
    const last_bits = bitmap[last] & tail;
    if (expected == 0)
        return (first_bits | last_bits) == 0 and uniformStart(bitmap, 1, last, 0) == 1;
    if (expected == len)
        return first_bits == head and last_bits == tail and uniformStart(bitmap, 1, last, 0xff) == 1;
    return base.pop8(first_bits) + base.pop8(last_bits) + popcountSlice(bitmap[1..last]) == expected;
}
