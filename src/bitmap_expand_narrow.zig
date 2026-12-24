//! 8-bit and 16-bit AVX2+POPCNT bulk backward bitmap expansion:
//! keeps L1-resident inputs inline with byte-aligned runs and zero call overhead,
//! aligns backward 256-bit stores to 32-byte boundaries for L2/L3-scale buffers,
//! uses AVX2 vectorized uniform fills and 32B-aligned short backward copies, and
//! expands mixed blocks via suffix-window VPSHUFB with zero page-edge checks.
const std = @import("std");
const avx2 = @import("intrinsics/x86_avx2.zig");
const compact_x86 = @import("ops/compact_x86.zig");
const expand_x86 = @import("ops/expand_x86.zig");
const expand_word = @import("ops/expand_word_x86.zig");
const common = @import("bitmap_expand.zig");

const Bytes16 = @Vector(16, u8);
const Bytes32 = @Vector(32, u8);

pub fn supported(comptime T: type) bool {
    return (@sizeOf(T) == 1 or @sizeOf(T) == 2) and compact_x86.supported(u8, 8);
}

/// Vectorized AVX2 slice fill for 8-bit and 16-bit elements.
/// Short fills (< 256 B) emit direct vector stores with zero alignment arithmetic;
/// longer fills align the 4x32B store loop to 32 bytes to avoid 64B line splits.
pub inline fn fillSlice(comptime T: type, dst: []T, fill: T) void {
    const W = 32 / @sizeOf(T);
    const Vec32 = @Vector(W, T);
    const splat32: Vec32 = @splat(fill);
    const n = dst.len;
    if (n * @sizeOf(T) >= 256) {
        dst[0..W].* = splat32;
        const misalign_bytes = @intFromPtr(dst.ptr) & 31;
        var i: usize = (32 - misalign_bytes) / @sizeOf(T);
        while (n - i >= 4 * W) : (i += 4 * W) {
            dst[i..][0..W].* = splat32;
            dst[i + W ..][0..W].* = splat32;
            dst[i + 2 * W ..][0..W].* = splat32;
            dst[i + 3 * W ..][0..W].* = splat32;
        }
        while (n - i >= W) : (i += W) {
            dst[i..][0..W].* = splat32;
        }
        if (i < n) {
            dst[n - W ..][0..W].* = splat32;
        }
        return;
    }
    if (n >= W) {
        var i: usize = 0;
        while (n - i >= W) : (i += W) {
            dst[i..][0..W].* = splat32;
        }
        if (i < n) {
            dst[n - W ..][0..W].* = splat32;
        }
        return;
    }
    const H = 16 / @sizeOf(T);
    const Q = 8 / @sizeOf(T);
    if (n >= H) {
        const splat16: @Vector(H, T) = @splat(fill);
        dst[0..H].* = splat16;
        dst[n - H ..][0..H].* = splat16;
    } else if (n >= Q) {
        const splat8: @Vector(Q, T) = @splat(fill);
        dst[0..Q].* = splat8;
        dst[n - Q ..][0..Q].* = splat8;
    } else {
        for (dst) |*slot| slot.* = fill;
    }
}

/// Backward copy safe whenever dst.ptr >= src.ptr (in-place expand) or disjoint.
/// Uses inline 32-byte AVX2 stores (aligned to 32B when >= 256 B and separated
/// by >= 32 B) for runs up to 1024 B to avoid PLT overhead and 64B line splits.
inline fn copyRunBackward(comptime T: type, dst: []T, src: []const T, in_place: bool) void {
    const n = dst.len;
    const W = 32 / @sizeOf(T);
    if (n * @sizeOf(T) <= 1024 and n >= W and (n % W) == 0) {
        if (n * @sizeOf(T) >= 256 and (!in_place or @intFromPtr(dst.ptr) >= @intFromPtr(src.ptr + W))) {
            // dst >= src + W guarantees dst[n-W..n] does not touch src[0..n]
            // and aligned backward stores never overwrite src[0..W].
            const top: @Vector(W, T) = src[n - W ..][0..W].*;
            dst[n - W ..][0..W].* = top;
            const tail_mis = (@intFromPtr(dst.ptr + n) & 31) / @sizeOf(T);
            var i: usize = n - (if (tail_mis == 0) W else tail_mis);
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
                const v: @Vector(W, T) = src[i..][0..W].*;
                dst[i..][0..W].* = v;
            }
            if (i > 0) {
                const head: @Vector(W, T) = src[0..W].*;
                dst[0..W].* = head;
            }
            return;
        }
        var i = n;
        while (i >= W) {
            i -= W;
            const v: @Vector(W, T) = src[i..][0..W].*;
            dst[i..][0..W].* = v;
        }
        return;
    }
    if (!in_place or @intFromPtr(dst.ptr) >= @intFromPtr(src.ptr + n)) {
        @memcpy(dst, src);
    } else {
        @memmove(dst, src);
    }
}

inline fn writeUniformNarrow(
    comptime T: type,
    src: []const T,
    dst: []T,
    input: *usize,
    output: *usize,
    len: usize,
    is_null: bool,
    fill: T,
    in_place: bool,
) void {
    output.* -= len;
    if (is_null) {
        fillSlice(T, dst[output.*..][0..len], fill);
    } else {
        input.* -= len;
        copyRunBackward(T, dst[output.*..][0..len], src[input.*..][0..len], in_place);
    }
}

inline fn expandBytes32(comptime T: type, src: [*]const T, dst: [*]T, input: *usize, output: *usize, bits: u32, fill: T) void {
    const b0: u8 = @truncate(bits);
    const b1: u8 = @truncate(bits >> 8);
    const b2: u8 = @truncate(bits >> 16);
    const b3: u8 = @truncate(bits >> 24);
    const inp = input.*;
    const k_hi: usize = @popCount(@as(u16, @truncate(bits >> 16)));
    const k_all: usize = @popCount(bits);
    const out = output.* - 32;
    const splat16: Bytes16 = @splat(@as(u8, @bitCast(fill)));
    const splat32: Bytes32 = @splat(@as(u8, @bitCast(fill)));

    const d_hi: Bytes16 = @bitCast(@as(@Vector(16, T), src[inp - 16 ..][0..16].*));
    const d_lo: Bytes16 = @bitCast(@as(@Vector(16, T), src[inp - k_hi - 16 ..][0..16].*));
    const e_hi = avx2.shuffleBytes128(d_hi ^ splat16, expand_x86.suffixControlBytes16(b2, b3));
    const e_lo = avx2.shuffleBytes128(d_lo ^ splat16, expand_x86.suffixControlBytes16(b0, b1));
    const full: @Vector(32, T) = @bitCast(std.simd.join(e_lo, e_hi) ^ splat32);
    dst[out..][0..32].* = full;
    output.* = out;
    input.* = inp - k_all;
}

inline fn expandWords32(comptime T: type, src: [*]const T, dst: [*]T, input: *usize, output: *usize, bits: u32, fill: T) void {
    const b0: u8 = @truncate(bits);
    const b1: u8 = @truncate(bits >> 8);
    const b2: u8 = @truncate(bits >> 16);
    const b3: u8 = @truncate(bits >> 24);
    const inp = input.*;
    const k3: usize = @popCount(b3);
    const k23: usize = @popCount(@as(u16, @truncate(bits >> 16)));
    const k123: usize = @popCount(bits >> 8);
    const k_all: usize = @popCount(bits);
    const out = output.* - 32;
    const splat16: Bytes16 = @bitCast(@as(@Vector(8, T), @splat(fill)));
    const splat32: Bytes32 = @bitCast(@as(@Vector(16, T), @splat(fill)));

    const d3: Bytes16 = @bitCast(@as(@Vector(8, T), src[inp - 8 ..][0..8].*));
    const d2: Bytes16 = @bitCast(@as(@Vector(8, T), src[inp - k3 - 8 ..][0..8].*));
    const e3 = avx2.shuffleBytes128(d3 ^ splat16, expand_word.expand8_suffix_controls[b3]);
    const e2 = avx2.shuffleBytes128(d2 ^ splat16, expand_word.expand8_suffix_controls[b2]);
    const hi: @Vector(16, T) = @bitCast(std.simd.join(e2, e3) ^ splat32);
    dst[out + 16 ..][0..16].* = hi;

    const d1: Bytes16 = @bitCast(@as(@Vector(8, T), src[inp - k23 - 8 ..][0..8].*));
    const d0: Bytes16 = @bitCast(@as(@Vector(8, T), src[inp - k123 - 8 ..][0..8].*));
    const e1 = avx2.shuffleBytes128(d1 ^ splat16, expand_word.expand8_suffix_controls[b1]);
    const e0 = avx2.shuffleBytes128(d0 ^ splat16, expand_word.expand8_suffix_controls[b0]);
    const lo: @Vector(16, T) = @bitCast(std.simd.join(e0, e1) ^ splat32);
    dst[out..][0..16].* = lo;

    output.* = out;
    input.* = inp - k_all;
}

inline fn expandGroup32(comptime T: type, src: [*]const T, dst: [*]T, input: *usize, output: *usize, bits: u32, fill: T) void {
    if (@sizeOf(T) == 1) {
        expandBytes32(T, src, dst, input, output, bits, fill);
    } else {
        expandWords32(T, src, dst, input, output, bits, fill);
    }
}

inline fn expandSuffix8(comptime T: type, src: []const T, dst: []T, input: *usize, output: *usize, mask: u8, fill: T) void {
    output.* -= 8;
    const values: @Vector(8, T) = src[input.* - 8 ..][0..8].*;
    input.* -= @popCount(mask);
    if (@sizeOf(T) == 1) {
        dst[output.*..][0..8].* = expand_x86.expandSuffixBytes8(T, values, mask, fill);
    } else {
        dst[output.*..][0..8].* = expand_word.expandSuffix8(T, values, mask, fill);
    }
}

inline fn expandSparseBlock32(comptime T: type, src: []const T, dst: []T, input: *usize, output: *usize, bits: u32, fill: T) void {
    const out = output.* - 32;
    fillSlice(T, dst[out..][0..32], fill);
    var m = bits;
    var inp = input.*;
    while (m != 0) {
        const lane: u5 = @intCast(31 - @clz(m));
        m ^= @as(u32, 1) << lane;
        inp -= 1;
        dst[out + lane] = src[inp];
    }
    input.* = inp;
    output.* = out;
}

inline fn expandRem0_64(
    comptime T: type,
    src: []const T,
    dst: []T,
    bitmap: []const u8,
    start: usize,
    input: *usize,
    output: *usize,
    fill: T,
    in_place: bool,
) void {
    const align_bytes: usize = 32 / (8 * @sizeOf(T));
    while (output.* >= 64 and input.* >= 64 and input.* != output.*) {
        const end = (start + output.*) / 8;
        const bits64 = std.mem.readInt(u64, bitmap[end - 8 ..][0..8], .little);
        if (bits64 == 0 or bits64 == std.math.maxInt(u64)) {
            const lower = end - output.* / 8;
            const is_null = bits64 == 0;
            const byte_pat: u8 = @truncate(bits64);
            if (end - lower >= 16 and std.mem.readInt(u64, bitmap[end - 16 ..][0..8], .little) == bits64) {
                const first = common.uniformStart(bitmap, lower, end - 16, byte_pat);
                const run_bytes = (end - first) & ~(align_bytes - 1);
                writeUniformNarrow(T, src, dst, input, output, run_bytes * 8, is_null, fill, in_place);
            } else {
                writeUniformNarrow(T, src, dst, input, output, 64, is_null, fill, in_place);
            }
        } else {
            expandGroup32(T, src.ptr, dst.ptr, input, output, @truncate(bits64 >> 32), fill);
            expandGroup32(T, src.ptr, dst.ptr, input, output, @truncate(bits64), fill);
        }
    }
}

inline fn expandRemUnaligned_64(
    comptime T: type,
    src: []const T,
    dst: []T,
    bitmap: []const u8,
    start: usize,
    rem: u3,
    input: *usize,
    output: *usize,
    fill: T,
    in_place: bool,
) void {
    const align_bytes: usize = 32 / (8 * @sizeOf(T));
    const inv_rem: u6 = @intCast(64 - @as(u7, rem));
    while (output.* >= 64 and input.* >= 64 and input.* != output.*) {
        const byte_start = (start + output.* - 64) / 8;
        const lo = std.mem.readInt(u64, bitmap[byte_start..][0..8], .little);
        const hi: u64 = bitmap[byte_start + 8];
        const bits64 = (lo >> rem) | (hi << inv_rem);
        if (bits64 == 0 or bits64 == std.math.maxInt(u64)) {
            const is_null = bits64 == 0;
            const byte_pat: u8 = @truncate(bits64);
            const lower = byte_start - (output.* - 64) / 8;
            if (bitmap[byte_start] == byte_pat and byte_start - lower >= 8 and
                std.mem.readInt(u64, bitmap[byte_start - 8 ..][0..8], .little) == bits64)
            {
                const first = common.uniformStart(bitmap, lower, byte_start - 8, byte_pat);
                const run_bytes = (byte_start - first) & ~(align_bytes - 1);
                writeUniformNarrow(T, src, dst, input, output, 64 + run_bytes * 8, is_null, fill, in_place);
            } else {
                writeUniformNarrow(T, src, dst, input, output, 64, is_null, fill, in_place);
            }
        } else {
            expandGroup32(T, src.ptr, dst.ptr, input, output, @truncate(bits64 >> 32), fill);
            expandGroup32(T, src.ptr, dst.ptr, input, output, @truncate(bits64), fill);
        }
    }
}

noinline fn expandLargeBulk(
    comptime T: type,
    src: []const T,
    bitmap: []const u8,
    start: usize,
    dst: []T,
    input: *usize,
    output: *usize,
    fill: T,
    in_place: bool,
) void {
    const elems_per_32: usize = 32 / @sizeOf(T);
    const base_elems = @intFromPtr(dst.ptr) / @sizeOf(T);
    while (output.* != 0 and input.* != 0 and input.* != output.* and (base_elems + output.*) % 8 != 0) {
        output.* -= 1;
        dst[output.*] = common.takeLane(T, src, input, bitmap, start + output.*, fill);
    }
    while (output.* >= 8 and input.* >= 8 and input.* != output.* and (base_elems + output.*) % elems_per_32 != 0) {
        const bit_pos = start + output.* - 8;
        const byte_idx = bit_pos / 8;
        const bit_rem: u3 = @truncate(bit_pos);
        const mask8: u8 = if (bit_rem == 0)
            bitmap[byte_idx]
        else
            @truncate((@as(u16, bitmap[byte_idx]) | (@as(u16, bitmap[byte_idx + 1]) << 8)) >> bit_rem);
        expandSuffix8(T, src, dst, input, output, mask8, fill);
    }
    const rem: u3 = @truncate(start + output.*);
    if (rem == 0) {
        expandRem0_64(T, src, dst, bitmap, start, input, output, fill, in_place);
        if (output.* >= 32 and input.* >= 32 and input.* != output.*) {
            const end = (start + output.*) / 8;
            const bits = std.mem.readInt(u32, bitmap[end - 4 ..][0..4], .little);
            expandGroup32(T, src.ptr, dst.ptr, input, output, bits, fill);
        }
    } else {
        expandRemUnaligned_64(T, src, dst, bitmap, start, rem, input, output, fill, in_place);
        if (output.* >= 32 and input.* >= 32 and input.* != output.*) {
            const byte_start = (start + output.* - 32) / 8;
            const lo: u64 = std.mem.readInt(u32, bitmap[byte_start..][0..4], .little);
            const hi: u64 = bitmap[byte_start + 4];
            const bits: u32 = @truncate((lo | (hi << 32)) >> rem);
            expandGroup32(T, src.ptr, dst.ptr, input, output, bits, fill);
        }
    }
}

pub inline fn expandBackward(
    comptime T: type,
    src: []const T,
    bitmap: []const u8,
    start: usize,
    dst: []T,
    fill: T,
    in_place: bool,
) void {
    var input = src.len;
    var output = dst.len;

    const large_threshold: usize = 16384 / @sizeOf(T);
    if (output >= large_threshold and input >= 64) {
        expandLargeBulk(T, src, bitmap, start, dst, &input, &output, fill, in_place);
    }

    while (output != 0 and input != 0 and input != output and (start + output) % 8 != 0) {
        output -= 1;
        dst[output] = common.takeLane(T, src, &input, bitmap, start + output, fill);
    }

    // Inline 64-element loop for L1-resident medium buffers (512..4096 elems).
    while (output >= 64 and input >= 64 and input != output) {
        const end = (start + output) / 8;
        const bits64 = std.mem.readInt(u64, bitmap[end - 8 ..][0..8], .little);
        if (bits64 == 0 or bits64 == std.math.maxInt(u64)) {
            const lower = end - output / 8;
            const is_null = bits64 == 0;
            const byte_pat: u8 = @truncate(bits64);
            if (end - lower >= 16 and std.mem.readInt(u64, bitmap[end - 16 ..][0..8], .little) == bits64) {
                const first = common.uniformStart(bitmap, lower, end - 16, byte_pat);
                writeUniformNarrow(T, src, dst, &input, &output, (end - first) * 8, is_null, fill, in_place);
            } else {
                writeUniformNarrow(T, src, dst, &input, &output, 64, is_null, fill, in_place);
            }
        } else {
            expandGroup32(T, src.ptr, dst.ptr, &input, &output, @truncate(bits64 >> 32), fill);
            expandGroup32(T, src.ptr, dst.ptr, &input, &output, @truncate(bits64), fill);
        }
    }

    while (output >= 32 and input >= 32 and input != output) {
        const end = (start + output) / 8;
        const bits = std.mem.readInt(u32, bitmap[end - 4 ..][0..4], .little);
        if (bits == 0) {
            output -= 32;
            fillSlice(T, dst[output..][0..32], fill);
        } else if (bits == 0xffffffff) {
            writeUniformNarrow(T, src, dst, &input, &output, 32, false, fill, in_place);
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
        } else if (@popCount(bits) <= 4 and (!in_place or output - 32 >= input)) {
            expandSparseBlock32(T, src, dst, &input, &output, bits, fill);
        } else {
            break;
        }
    }

    if (@sizeOf(T) == 1) {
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
        const byte_idx = (start + output - 8) / 8;
        expandSuffix8(T, src, dst, &input, &output, bitmap[byte_idx], fill);
    }

    while (output >= 8 and input != 0 and input != output) {
        output -= 8;
        const bits = bitmap[(start + output) / 8];
        if (bits == 0) {
            dst[output..][0..8].* = @splat(fill);
        } else {
            const count: usize = @popCount(bits);
            input -= count;
            dst[output..][0..8].* = expand_x86.load(T, 8, src[input..][0..count], bits, fill);
        }
    }

    while (output != 0 and input != 0 and input != output) {
        output -= 1;
        dst[output] = common.takeLane(T, src, &input, bitmap, start + output, fill);
    }

    if (input == 0) {
        fillSlice(T, dst[0..output], fill);
    } else if (!in_place) {
        @memcpy(dst[0..output], src[0..input]);
    }
}
