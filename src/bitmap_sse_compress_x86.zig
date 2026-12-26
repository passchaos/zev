//! 128-bit SSSE3+POPCNT bulk forward bitmap compression for all 10 element
//! types (`u8..f64`) on non-AVX2 x86_64 targets.
const std = @import("std");
const bitmaps = @import("bitmap_window.zig");
const compact_bytes = @import("ops/compact_bytes.zig");
const compact_x86 = @import("ops/compact_x86.zig");
const compact_word = @import("ops/compact_word_x86.zig");
const compact_wide = @import("ops/compact_wide_x86.zig");
const compact_sse = @import("ops/compact_sse_x86.zig");
const sse = @import("bitmap_sse_x86.zig");

const Bytes16 = sse.Bytes16;
const shuffleBytes128 = sse.shuffleBytes128;
const ctzNonZero32 = sse.ctzNonZero32;
const ctzNonZero64 = sse.ctzNonZero64;
const copyRunForward = sse.copyRunForward;

pub const supported = sse.supported;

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

inline fn copySelected(comptime T: type, src: []const T, dst: []T, output: *usize, mask: u8) void {
    var bits = mask;
    while (bits != 0) {
        const lane = ctzNonZero32(bits);
        bits &= bits - 1;
        dst[output.*] = src[lane];
        output.* += 1;
    }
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
