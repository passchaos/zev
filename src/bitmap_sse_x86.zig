//! 128-bit SSSE3+POPCNT bulk forward bitmap compression and backward bitmap
//! expansion for all 10 element types (`u8..f64`) on non-AVX2 x86_64 targets.
const std = @import("std");
const builtin = @import("builtin");
const bitmaps = @import("bitmap_window.zig");
const avx2 = @import("intrinsics/x86_avx2.zig");
const compact_bytes = @import("ops/compact_bytes.zig");
const compact_x86 = @import("ops/compact_x86.zig");
const compact_word = @import("ops/compact_word_x86.zig");
const compact_wide = @import("ops/compact_wide_x86.zig");
const compact_sse = @import("ops/compact_sse_x86.zig");
const expand_x86 = @import("ops/expand_x86.zig");
const expand_word = @import("ops/expand_word_x86.zig");
const common = @import("bitmap_expand.zig");

const Bytes16 = @Vector(16, u8);
const shuffleBytes128 = avx2.shuffleBytes128;

pub fn supported(comptime T: type) bool {
    return compact_sse.supported(T, 16 / @sizeOf(T));
}

inline fn perm8Control(comptime table: *const [256]u64, bits: u8) Bytes16 {
    return @bitCast(@Vector(2, u64){ table[bits], 0 });
}

inline fn compressWords8(comptime T: type, value: @Vector(8, T), bits: u8) @Vector(8, T) {
    return @bitCast(shuffleBytes128(@bitCast(value), compact_word.compress8_controls[bits]));
}

inline fn compressDwords4(comptime T: type, value: @Vector(4, T), bits: u4) @Vector(4, T) {
    return @bitCast(shuffleBytes128(@bitCast(value), compact_wide.dword4_shuf[bits]));
}

inline fn compressQwords2(comptime T: type, value: @Vector(2, T), bits: u2) @Vector(2, T) {
    return @bitCast(shuffleBytes128(@bitCast(value), compact_wide.qword2_compress_controls[bits]));
}

const x86_needs_bsf = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
    !std.Target.x86.featureSetHas(builtin.cpu.features, .bmi);

inline fn ctzNonZero32(bits: u32) usize {
    if (comptime x86_needs_bsf) {
        return asm ("bsfl %[bits], %[idx]"
            : [idx] "=r" (-> u32),
            : [bits] "r" (bits),
        );
    }
    return @ctz(bits);
}

inline fn ctzNonZero64(bits: u64) usize {
    if (comptime x86_needs_bsf) {
        return asm ("bsfq %[bits], %[idx]"
            : [idx] "=r" (-> u64),
            : [bits] "r" (bits),
        );
    }
    return @ctz(bits);
}

inline fn copySelected(comptime T: type, src: []const T, dst: []T, output: *usize, mask: u8) void {
    var bits = mask;
    while (bits != 0) {
        const lane = ctzNonZero32(bits);
        bits &= bits - 1;
        dst[output.*] = src[lane];
        output.* += 1;
    }
}

const expand4_suffix_controls: [16]Bytes16 align(64) = blk: {
    var table: [16]Bytes16 = undefined;
    for (&table, 0..) |*row, bits| {
        var bytes: [16]u8 = @splat(0x80);
        var rank: usize = 4 - @popCount(bits);
        for (0..4) |lane| {
            if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
                for (0..4) |k| bytes[4 * lane + k] = @intCast(4 * rank + k);
                rank += 1;
            }
        }
        row.* = bytes;
    }
    break :blk table;
};

const expand2_suffix_controls: [4]Bytes16 align(64) = blk: {
    var table: [4]Bytes16 = undefined;
    for (&table, 0..) |*row, bits| {
        var bytes: [16]u8 = @splat(0x80);
        var rank: usize = 2 - @popCount(bits);
        for (0..2) |lane| {
            if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
                for (0..8) |k| bytes[8 * lane + k] = @intCast(8 * rank + k);
                rank += 1;
            }
        }
        row.* = bytes;
    }
    break :blk table;
};

inline fn shuffleFill16(comptime lanes: usize, comptime T: type, data: Bytes16, control: Bytes16, fill: T) @Vector(lanes, T) {
    const splat: Bytes16 = @bitCast(@as(@Vector(lanes, T), @splat(fill)));
    return @bitCast(shuffleBytes128(data ^ splat, control) ^ splat);
}

inline fn expandSuffix4(comptime T: type, value: @Vector(4, T), bits: u4, fill: T) @Vector(4, T) {
    return shuffleFill16(4, T, @bitCast(value), expand4_suffix_controls[bits], fill);
}

inline fn expandSuffix2(comptime T: type, value: @Vector(2, T), bits: u2, fill: T) @Vector(2, T) {
    return shuffleFill16(2, T, @bitCast(value), expand2_suffix_controls[bits], fill);
}

/// Vectorized 16-byte SSE2 slice fill for all element types.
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

inline fn copyRunForward(comptime T: type, dst: []T, src: []const T, in_place: bool) void {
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

inline fn copyRunBackward(comptime T: type, dst: []T, src: []const T, in_place: bool) void {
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

inline fn packBytes16(comptime T: type, src: [*]const T, dst: [*]T, input: usize, output: *usize, bits16: u16) void {
    const b0: u8 = @truncate(bits16);
    const b1: u8 = @truncate(bits16 >> 8);
    const o0 = output.*;
    const v01: Bytes16 = @bitCast(@as(@Vector(16, T), src[input..][0..16].*));
    const g0 = shuffleBytes128(v01, perm8Control(&compact_bytes.permutations, b0));
    const g1 = shuffleBytes128(v01, perm8Control(&compact_x86.permutations_hi, b1));
    dst[o0..][0..8].* = @as(@Vector(8, T), @bitCast(std.simd.extract(g0, 0, 8)));
    dst[o0 + compact_bytes.counts[b0] ..][0..8].* = @as(@Vector(8, T), @bitCast(std.simd.extract(g1, 0, 8)));
    output.* = o0 + @popCount(bits16);
}

inline fn packWords32(comptime T: type, src: [*]const T, dst: [*]T, input: usize, output: *usize, bits: u32) void {
    const b0: u8 = @truncate(bits);
    const b1: u8 = @truncate(bits >> 8);
    const b2: u8 = @truncate(bits >> 16);
    const b3: u8 = @truncate(bits >> 24);
    const o0 = output.*;
    const c0: usize = @popCount(b0);
    const c01: usize = @popCount(@as(u16, @truncate(bits)));
    const c2: usize = @popCount(b2);
    const v0: @Vector(8, T) = src[input..][0..8].*;
    const v1: @Vector(8, T) = src[input + 8 ..][0..8].*;
    const v2: @Vector(8, T) = src[input + 16 ..][0..8].*;
    const v3: @Vector(8, T) = src[input + 24 ..][0..8].*;
    dst[o0..][0..8].* = compressWords8(T, v0, b0);
    dst[o0 + c0 ..][0..8].* = compressWords8(T, v1, b1);
    dst[o0 + c01 ..][0..8].* = compressWords8(T, v2, b2);
    dst[o0 + c01 + c2 ..][0..8].* = compressWords8(T, v3, b3);
    output.* = o0 + @popCount(bits);
}

inline fn packByte(comptime T: type, src: [*]const T, dst: [*]T, input: usize, output: *usize, mask: u8) void {
    if (@sizeOf(T) == 1) {
        dst[output.*..][0..8].* = compact_sse.compress(T, 8, src[input..][0..8].*, mask);
        output.* += @popCount(mask);
    } else if (@sizeOf(T) == 2) {
        dst[output.*..][0..8].* = compressWords8(T, src[input..][0..8].*, mask);
        output.* += @popCount(mask);
    } else if (@sizeOf(T) == 4) {
        const lo4: u4 = @truncate(mask);
        const hi4: u4 = @truncate(mask >> 4);
        const o0 = output.*;
        const v0: @Vector(4, T) = src[input..][0..4].*;
        const v1: @Vector(4, T) = src[input + 4 ..][0..4].*;
        dst[o0..][0..4].* = compressDwords4(T, v0, lo4);
        dst[o0 + @popCount(lo4) ..][0..4].* = compressDwords4(T, v1, hi4);
        output.* = o0 + @popCount(mask);
    } else {
        inline for (0..2) |k| {
            const nib: u4 = @truncate(mask >> (k * 4));
            const b0: u2 = @truncate(nib);
            const b1: u2 = @truncate(nib >> 2);
            const o0 = output.*;
            const v0: @Vector(2, T) = src[input + k * 4 ..][0..2].*;
            const v1: @Vector(2, T) = src[input + k * 4 + 2 ..][0..2].*;
            dst[o0..][0..2].* = compressQwords2(T, v0, b0);
            dst[o0 + @popCount(b0) ..][0..2].* = compressQwords2(T, v1, b1);
            output.* = o0 + @popCount(nib);
        }
    }
}

inline fn packGroup32(comptime T: type, src: [*]const T, dst: [*]T, input: usize, output: *usize, bits: u32) void {
    if (@sizeOf(T) == 1) {
        packBytes16(T, src, dst, input, output, @truncate(bits));
        packBytes16(T, src, dst, input + 16, output, @truncate(bits >> 16));
    } else if (@sizeOf(T) == 2) {
        packWords32(T, src, dst, input, output, bits);
    } else {
        inline for (0..4) |i| packByte(T, src, dst, input + i * 8, output, @truncate(bits >> (i * 8)));
    }
}

fn uniformEnd(bitmap: [*]const u8, first: usize, end: usize, byte: u8) usize {
    const word = @as(u64, byte) * 0x0101_0101_0101_0101;
    var next = first;
    while (end - next >= 8 and std.mem.readInt(u64, bitmap[next..][0..8], .little) == word) next += 8;
    if (next != first) {
        while (next < end and bitmap[next] == byte) next += 1;
    }
    return next;
}

pub inline fn compressForward(comptime T: type, src: []const T, window: bitmaps.Window, dst: []T, in_place: bool) void {
    const bitmap = window.bytes;
    const start: usize = window.start;
    var output: usize = 0;
    var head_elems: usize = 0;

    if (start != 0) {
        head_elems = @min(src.len, 8 - start);
        const mask = if (head_elems == 8 - start) bitmap[0] else bitmap[0] & window.tailMask();
        const shifted = mask >> window.start;
        if (comptime @sizeOf(T) <= 2) {
            if (src.len >= 8 and shifted != 0) {
                output = compact_sse.store(T, 8, dst, src[0..8].*, shifted);
            } else {
                copySelected(T, src, dst, &output, shifted);
            }
        } else {
            copySelected(T, src, dst, &output, shifted);
        }
    }

    const s_src = src[head_elems..];
    const bmp = bitmap[@intFromBool(start != 0)..];
    const end = s_src.len / 8;
    var input: usize = 0;

    if (dst.len - output >= 8) {
        if (comptime @sizeOf(T) <= 2) {
            while (s_src.len - input >= 64 and dst.len - output >= 8) {
                const index = input / 8;
                const bits64 = std.mem.readInt(u64, bmp[index..][0..8], .little);
                if (bits64 == 0 or bits64 == std.math.maxInt(u64)) {
                    const len = (uniformEnd(bmp.ptr, index + 8, end, @truncate(bits64)) - index) * 8;
                    if (bits64 != 0) {
                        copyRunForward(T, dst[output..][0..len], s_src[input..][0..len], in_place);
                        output += len;
                    }
                    input += len;
                } else {
                    if (dst.len - output < 64) {
                        @branchHint(.unlikely);
                        if (dst.len - output < @as(usize, @popCount(bits64)) + 8) break;
                    }
                    packGroup32(T, s_src.ptr, dst.ptr, input, &output, @truncate(bits64));
                    packGroup32(T, s_src.ptr, dst.ptr, input + 32, &output, @truncate(bits64 >> 32));
                    input += 64;
                }
            }
        }

        while (s_src.len - input >= 32 and dst.len - output >= 8) {
            const index = input / 8;
            const bits = std.mem.readInt(u32, bmp[index..][0..4], .little);
            if (bits == 0 or bits == 0xffffffff) {
                const len = (uniformEnd(bmp.ptr, index + 4, end, @truncate(bits)) - index) * 8;
                if (bits != 0) {
                    copyRunForward(T, dst[output..][0..len], s_src[input..][0..len], in_place);
                    output += len;
                }
                input += len;
            } else if (comptime @sizeOf(T) >= 4) {
                const count32: usize = @popCount(bits);
                const sparse_limit = if (@sizeOf(T) == 8) 8 else 4;
                if (count32 <= sparse_limit) {
                    var m = bits;
                    while (m != 0) {
                        const lane = ctzNonZero32(m);
                        m &= m - 1;
                        dst[output] = s_src[input + lane];
                        output += 1;
                    }
                    input += 32;
                } else {
                    const overhang = if (@sizeOf(T) == 8) 2 else 4;
                    if (dst.len - output < 32 and dst.len - output < count32 + overhang) break;
                    packGroup32(T, s_src.ptr, dst.ptr, input, &output, bits);
                    input += 32;
                }
            } else {
                if (dst.len - output < 32 and dst.len - output < @as(usize, @popCount(bits)) + 8) break;
                packGroup32(T, s_src.ptr, dst.ptr, input, &output, bits);
                input += 32;
            }
        }

        if (comptime @sizeOf(T) == 1) {
            while (s_src.len - input >= 16 and dst.len - output >= 16) : (input += 16) {
                const bits16 = std.mem.readInt(u16, bmp[input / 8 ..][0..2], .little);
                if (bits16 != 0) packBytes16(T, s_src.ptr, dst.ptr, input, &output, bits16);
            }
        }

        while (s_src.len - input >= 8 and dst.len - output >= 8) : (input += 8) {
            const mask = bmp[input / 8];
            if (mask != 0) packByte(T, s_src.ptr, dst.ptr, input, &output, mask);
        }
    }

    while (s_src.len - input >= 64 and output != dst.len) : (input += 64) {
        var w = std.mem.readInt(u64, bmp[input / 8 ..][0..8], .little);
        while (w != 0) {
            const lane = ctzNonZero64(w);
            w &= w - 1;
            dst[output] = s_src[input + lane];
            output += 1;
        }
    }
    while (s_src.len - input >= 8 and output != dst.len) : (input += 8) {
        const mask = bmp[input / 8];
        if (mask != 0) {
            if (comptime @sizeOf(T) <= 2) {
                output += compact_sse.store(T, 8, dst[output..], s_src[input..][0..8].*, mask);
            } else {
                copySelected(T, s_src[input..], dst, &output, mask);
            }
        }
    }
    if (output != dst.len) {
        copySelected(T, s_src[input..], dst, &output, bmp[input / 8] & window.tailMask());
    }
}

inline fn writeUniformSse(comptime T: type, src: []const T, dst: []T, input: *usize, output: *usize, len: usize, is_null: bool, fill: T, in_place: bool) void {
    output.* -= len;
    if (is_null) fillSlice(T, dst[output.*..][0..len], fill) else {
        input.* -= len;
        copyRunBackward(T, dst[output.*..][0..len], src[input.*..][0..len], in_place);
    }
}

inline fn expandByte(comptime T: type, src: [*]const T, dst: [*]T, input: *usize, output: *usize, byte: u8, fill: T) void {
    if (@sizeOf(T) == 1) {
        output.* -= 8;
        const values: @Vector(8, T) = src[input.* - 8 ..][0..8].*;
        input.* -= @popCount(byte);
        dst[output.*..][0..8].* = expand_x86.expandSuffixBytes8(T, values, byte, fill);
    } else if (@sizeOf(T) == 2) {
        output.* -= 8;
        const values: @Vector(8, T) = src[input.* - 8 ..][0..8].*;
        input.* -= @popCount(byte);
        dst[output.*..][0..8].* = expand_word.expandSuffix8(T, values, byte, fill);
    } else if (@sizeOf(T) == 4) {
        const lo4: u4 = @truncate(byte);
        const hi4: u4 = @truncate(byte >> 4);
        const inp = input.*;
        const out = output.* - 8;
        const d_hi: @Vector(4, T) = src[inp - 4 ..][0..4].*;
        const d_lo: @Vector(4, T) = src[inp - @popCount(hi4) - 4 ..][0..4].*;
        dst[out + 4 ..][0..4].* = expandSuffix4(T, d_hi, hi4, fill);
        dst[out..][0..4].* = expandSuffix4(T, d_lo, lo4, fill);
        output.* = out;
        input.* = inp - @popCount(byte);
    } else {
        inline for (0..2) |k| {
            const nib: u4 = @truncate(byte >> ((1 - k) * 4));
            const lo2: u2 = @truncate(nib);
            const hi2: u2 = @truncate(nib >> 2);
            const inp = input.*;
            const out = output.* - 4;
            const d_hi: @Vector(2, T) = src[inp - 2 ..][0..2].*;
            const d_lo: @Vector(2, T) = src[inp - @popCount(hi2) - 2 ..][0..2].*;
            dst[out + 2 ..][0..2].* = expandSuffix2(T, d_hi, hi2, fill);
            dst[out..][0..2].* = expandSuffix2(T, d_lo, lo2, fill);
            output.* = out;
            input.* = inp - @popCount(nib);
        }
    }
}

inline fn expandSparse32(comptime T: type, src: [*]const T, dst: [*]T, input: *usize, output: *usize, bits: u32, count: usize, fill: T) void {
    const out = output.* - 32;
    const base = input.* - count;
    var vals: [4]T = undefined;
    for (0..count) |k| vals[k] = src[base + k];
    const W = 16 / @sizeOf(T);
    const splat16: @Vector(W, T) = @splat(fill);
    inline for (0..(32 / W)) |k| dst[out + k * W ..][0..W].* = splat16;
    var m = bits;
    var k: usize = 0;
    while (m != 0) : (k += 1) {
        const lane = ctzNonZero32(m);
        m &= m - 1;
        dst[out + lane] = vals[k];
    }
    output.* = out;
    input.* = base;
}

inline fn expandGroup32(comptime T: type, src: [*]const T, dst: [*]T, input: *usize, output: *usize, bits: u32, fill: T) void {
    if (@sizeOf(T) == 1) {
        const b0: u8 = @truncate(bits);
        const b1: u8 = @truncate(bits >> 8);
        const b2: u8 = @truncate(bits >> 16);
        const b3: u8 = @truncate(bits >> 24);
        const inp = input.*;
        const k_hi: usize = @popCount(@as(u16, @truncate(bits >> 16)));
        const out = output.* - 32;
        const d_hi: @Vector(16, T) = src[inp - 16 ..][0..16].*;
        const d_lo: @Vector(16, T) = src[inp - k_hi - 16 ..][0..16].*;
        dst[out + 16 ..][0..16].* = expand_x86.expandSuffixBytes16(T, d_hi, b2, b3, fill);
        dst[out..][0..16].* = expand_x86.expandSuffixBytes16(T, d_lo, b0, b1, fill);
        output.* = out;
        input.* = inp - @popCount(bits);
    } else if (@sizeOf(T) == 2) {
        const b0: u8 = @truncate(bits);
        const b1: u8 = @truncate(bits >> 8);
        const b2: u8 = @truncate(bits >> 16);
        const b3: u8 = @truncate(bits >> 24);
        const inp = input.*;
        const k3: usize = @popCount(b3);
        const k23: usize = @popCount(@as(u16, @truncate(bits >> 16)));
        const k123: usize = @popCount(bits >> 8);
        const out = output.* - 32;
        const d3: @Vector(8, T) = src[inp - 8 ..][0..8].*;
        const d2: @Vector(8, T) = src[inp - k3 - 8 ..][0..8].*;
        const d1: @Vector(8, T) = src[inp - k23 - 8 ..][0..8].*;
        const d0: @Vector(8, T) = src[inp - k123 - 8 ..][0..8].*;
        dst[out + 24 ..][0..8].* = expand_word.expandSuffix8(T, d3, b3, fill);
        dst[out + 16 ..][0..8].* = expand_word.expandSuffix8(T, d2, b2, fill);
        dst[out + 8 ..][0..8].* = expand_word.expandSuffix8(T, d1, b1, fill);
        dst[out..][0..8].* = expand_word.expandSuffix8(T, d0, b0, fill);
        output.* = out;
        input.* = inp - @popCount(bits);
    } else {
        const count32: usize = @popCount(bits);
        if (count32 <= 4) {
            expandSparse32(T, src, dst, input, output, bits, count32, fill);
        } else {
            inline for (0..4) |i| expandByte(T, src, dst, input, output, @truncate(bits >> (24 - i * 8)), fill);
        }
    }
}

pub inline fn expandBackward(comptime T: type, src: []const T, bitmap: []const u8, start: usize, dst: []T, fill: T, in_place: bool) void {
    var input = src.len;
    var output = dst.len;

    while (output != 0 and input != 0 and input != output and (start + output) % 8 != 0) {
        output -= 1;
        dst[output] = common.takeLane(T, src, &input, bitmap, start + output, fill);
    }

    if (comptime @sizeOf(T) <= 2) {
        while (output >= 64 and input >= 64 and input != output) {
            const end = (start + output) / 8;
            const bits64 = std.mem.readInt(u64, bitmap[end - 8 ..][0..8], .little);
            if (bits64 == 0 or bits64 == std.math.maxInt(u64)) {
                const lower = end - output / 8;
                const is_null = bits64 == 0;
                const byte_pat: u8 = @truncate(bits64);
                if (end - lower >= 16 and std.mem.readInt(u64, bitmap[end - 16 ..][0..8], .little) == bits64) {
                    const first = common.uniformStart(bitmap, lower, end - 16, byte_pat);
                    writeUniformSse(T, src, dst, &input, &output, (end - first) * 8, is_null, fill, in_place);
                } else {
                    writeUniformSse(T, src, dst, &input, &output, 64, is_null, fill, in_place);
                }
            } else {
                expandGroup32(T, src.ptr, dst.ptr, &input, &output, @truncate(bits64 >> 32), fill);
                expandGroup32(T, src.ptr, dst.ptr, &input, &output, @truncate(bits64), fill);
            }
        }
    }

    while (output >= 32 and input >= 32 and input != output) {
        const end = (start + output) / 8;
        const bits = std.mem.readInt(u32, bitmap[end - 4 ..][0..4], .little);
        if (bits == 0 or bits == 0xffffffff) {
            const is_null = bits == 0;
            if (comptime @sizeOf(T) >= 4) {
                const lower = end - output / 8;
                const pattern: u64 = if (is_null) 0 else std.math.maxInt(u64);
                if (end - lower >= 12 and std.mem.readInt(u64, bitmap[end - 12 ..][0..8], .little) == pattern) {
                    const first = common.uniformStart(bitmap, lower, end - 12, @truncate(bits));
                    writeUniformSse(T, src, dst, &input, &output, (end - first) * 8, is_null, fill, in_place);
                    continue;
                }
            }
            writeUniformSse(T, src, dst, &input, &output, 32, is_null, fill, in_place);
        } else {
            expandGroup32(T, src.ptr, dst.ptr, &input, &output, bits, fill);
        }
    }

    while (output >= 32 and input != 0 and input != output) {
        const end = (start + output) / 8;
        const bits = std.mem.readInt(u32, bitmap[end - 4 ..][0..4], .little);
        if (bits == 0) {
            output -= 32;
            fillSlice(T, dst[output..][0..32], fill);
        } else break;
    }

    if (comptime @sizeOf(T) == 1) {
        while (output >= 16 and input >= 16 and input != output) {
            const end = (start + output) / 8;
            const lo_bits = bitmap[end - 2];
            const hi_bits = bitmap[end - 1];
            const values: @Vector(16, T) = src[input - 16 ..][0..16].*;
            output -= 16;
            input -= @as(usize, @popCount(lo_bits)) + @popCount(hi_bits);
            dst[output..][0..16].* = expand_x86.expandSuffixBytes16(T, values, lo_bits, hi_bits, fill);
        }
    }

    while (output >= 8 and input >= 8 and input != output) {
        expandByte(T, src.ptr, dst.ptr, &input, &output, bitmap[(start + output - 8) / 8], fill);
    }

    while (output >= 8 and input != 0 and input != output) {
        const byte = bitmap[(start + output - 8) / 8];
        if (byte == 0) {
            output -= 8;
            dst[output..][0..8].* = @splat(fill);
        } else if (comptime @sizeOf(T) <= 2) {
            output -= 8;
            const count: usize = @popCount(byte);
            input -= count;
            dst[output..][0..8].* = compact_sse.load(T, 8, src[input..][0..count], byte, fill);
        } else if (comptime @sizeOf(T) == 4) {
            inline for (0..2) |i| {
                output -= 4;
                const m4: u4 = @truncate(byte >> ((1 - i) * 4));
                const count: usize = @popCount(m4);
                input -= count;
                dst[output..][0..4].* = compact_sse.load(T, 4, src[input..][0..count], m4, fill);
            }
        } else {
            inline for (0..4) |i| {
                output -= 2;
                const m2: u2 = @truncate(byte >> ((3 - i) * 2));
                const count: usize = @popCount(m2);
                input -= count;
                dst[output..][0..2].* = compact_sse.load(T, 2, src[input..][0..count], m2, fill);
            }
        }
    }

    while (output != 0 and input != 0 and input != output) {
        output -= 1;
        dst[output] = common.takeLane(T, src, &input, bitmap, start + output, fill);
    }

    if (input == 0) {
        fillSlice(T, dst[0..output], fill);
    } else if (!in_place) {
        copyRunBackward(T, dst[0..output], src[0..input], false);
    }
}
