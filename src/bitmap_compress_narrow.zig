//! 8-bit and 16-bit AVX2+POPCNT bulk forward bitmap compression.
//! Uses unmasked in-bounds vector stores in the bulk region (where unread
//! source and exact written prefix bounds are guaranteed), inline AVX2 short
//! uniform run copies, in-bounds prefetch for 16-bit L3-scale buffers, and
//! exact-prefix SIMD/scalar stores at head/tail edges.
const std = @import("std");
const builtin = @import("builtin");
const bitmaps = @import("bitmap_window.zig");
const avx2 = @import("intrinsics/x86_avx2.zig");
const compact_bytes = @import("ops/compact_bytes.zig");
const compact_x86 = @import("ops/compact_x86.zig");
const compact_word = @import("ops/compact_word_x86.zig");

const Bytes16 = @Vector(16, u8);

pub fn supported(comptime T: type) bool {
    return (@sizeOf(T) == 1 or @sizeOf(T) == 2) and compact_x86.supported(u8, 8);
}

inline fn perm8Control(comptime table: *const [256]u64, bits: u8) Bytes16 {
    return @bitCast(@Vector(2, u64){ table[bits], 0 });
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

/// Forward copy safe whenever dst.ptr <= src.ptr (in-place compress) or disjoint.
/// Uses inline 32-byte AVX2 stores for short/medium runs (<= 512 bytes) to avoid
/// PLT overhead; delegates larger runs to libc memcpy/memmove.
inline fn copyRunForward(comptime T: type, dst: []T, src: []const T, in_place: bool) void {
    if (in_place and dst.ptr == src.ptr) return;
    const n = dst.len;
    const W = 32 / @sizeOf(T);
    if (n * @sizeOf(T) <= 512 and n >= W) {
        var i: usize = 0;
        while (n - i >= W) : (i += W) {
            const v: @Vector(W, T) = src[i..][0..W].*;
            dst[i..][0..W].* = v;
        }
        const H = 16 / @sizeOf(T);
        if (n - i >= H) {
            const v: @Vector(H, T) = src[i..][0..H].*;
            dst[i..][0..H].* = v;
            i += H;
        }
        if (n - i >= 8) {
            const v: @Vector(8, T) = src[i..][0..8].*;
            dst[i..][0..8].* = v;
            i += 8;
        }
        while (i < n) : (i += 1) dst[i] = src[i];
        return;
    }
    if (!in_place or @intFromPtr(dst.ptr + n) <= @intFromPtr(src.ptr)) {
        @memcpy(dst, src);
    } else {
        @memmove(dst, src);
    }
}

inline fn packBytes32(comptime T: type, src: [*]const T, dst: [*]T, input: usize, output: *usize, bits: u32) void {
    const b0: u8 = @truncate(bits);
    const b1: u8 = @truncate(bits >> 8);
    const b2: u8 = @truncate(bits >> 16);
    const b3: u8 = @truncate(bits >> 24);
    const o0 = output.*;
    // Balance Port 1 (popcnt) and Load ports using 256-byte counts LUT for b0, b2.
    const c0: usize = compact_bytes.counts[b0];
    const c01: usize = @popCount(@as(u16, @truncate(bits)));
    const c2: usize = compact_bytes.counts[b2];
    const c_all: usize = @popCount(bits);
    const v01: Bytes16 = @bitCast(@as(@Vector(16, T), src[input..][0..16].*));
    const v23: Bytes16 = @bitCast(@as(@Vector(16, T), src[input + 16 ..][0..16].*));
    const g0 = avx2.shuffleBytes128(v01, perm8Control(&compact_bytes.permutations, b0));
    const g1 = avx2.shuffleBytes128(v01, perm8Control(&compact_x86.permutations_hi, b1));
    const g2 = avx2.shuffleBytes128(v23, perm8Control(&compact_bytes.permutations, b2));
    const g3 = avx2.shuffleBytes128(v23, perm8Control(&compact_x86.permutations_hi, b3));
    dst[o0..][0..8].* = @as(@Vector(8, T), @bitCast(std.simd.extract(g0, 0, 8)));
    dst[o0 + c0 ..][0..8].* = @as(@Vector(8, T), @bitCast(std.simd.extract(g1, 0, 8)));
    dst[o0 + c01 ..][0..8].* = @as(@Vector(8, T), @bitCast(std.simd.extract(g2, 0, 8)));
    dst[o0 + c01 + c2 ..][0..8].* = @as(@Vector(8, T), @bitCast(std.simd.extract(g3, 0, 8)));
    output.* = o0 + c_all;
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
    const c_all: usize = @popCount(bits);
    const v0: @Vector(8, T) = src[input..][0..8].*;
    const v1: @Vector(8, T) = src[input + 8 ..][0..8].*;
    const v2: @Vector(8, T) = src[input + 16 ..][0..8].*;
    const v3: @Vector(8, T) = src[input + 24 ..][0..8].*;
    const p0 = compact_word.compress(T, 8, v0, b0);
    const p1 = compact_word.compress(T, 8, v1, b1);
    const p2 = compact_word.compress(T, 8, v2, b2);
    const p3 = compact_word.compress(T, 8, v3, b3);
    dst[o0..][0..8].* = p0;
    dst[o0 + c0 ..][0..8].* = p1;
    dst[o0 + c01 ..][0..8].* = p2;
    dst[o0 + c01 + c2 ..][0..8].* = p3;
    output.* = o0 + c_all;
}

inline fn packGroup32(comptime T: type, src: [*]const T, dst: [*]T, input: usize, output: *usize, bits: u32) void {
    if (@sizeOf(T) == 1) {
        packBytes32(T, src, dst, input, output, bits);
    } else {
        packWords32(T, src, dst, input, output, bits);
    }
}

inline fn packGroup8(comptime T: type, src: []const T, dst: []T, input: usize, output: *usize, mask: u8) void {
    const v: @Vector(8, T) = src[input..][0..8].*;
    if (@sizeOf(T) == 1) {
        dst[output.*..][0..8].* = compact_x86.compress(T, 8, v, mask);
    } else {
        dst[output.*..][0..8].* = compact_word.compress(T, 8, v, mask);
    }
    output.* += @popCount(mask);
}

fn uniformEnd(bitmap: [*]const u8, first: usize, end: usize, byte: u8) usize {
    const word = @as(u64, byte) * 0x0101_0101_0101_0101;
    var next = first;
    while (end - next >= 8 and std.mem.readInt(u64, bitmap[next..][0..8], .little) == word)
        next += 8;
    if (next != first) {
        while (next < end and bitmap[next] == byte) next += 1;
    }
    return next;
}

noinline fn handleValidRun(
    comptime T: type,
    src_ptr: [*]const T,
    src_len: usize,
    bmp_ptr: [*]const u8,
    dst_ptr: [*]T,
    input: *usize,
    output: *usize,
    in_place: bool,
) void {
    const index = input.* / 8;
    const end = src_len / 8;
    const len = (uniformEnd(bmp_ptr, index + 8, end, 0xff) - index) * 8;
    copyRunForward(T, dst_ptr[output.*..][0..len], src_ptr[input.*..][0..len], in_place);
    output.* += len;
    input.* += len;
}

noinline fn compressAlignedBulk(
    comptime T: type,
    src_ptr: [*]const T,
    src_len: usize,
    bmp_ptr: [*]const u8,
    dst_ptr: [*]T,
    dst_len: usize,
    in_place: bool,
    output_in: usize,
) struct { input: usize, output: usize } {
    var input: usize = 0;
    var output: usize = output_in;

    // 16-bit buffers at >= 1M rows (~2 MiB) spill L2 on P-cores; prefetch 512 B ahead
    // strictly inside src and dst to hide L3 RFO and demand-load latency.
    if (comptime @sizeOf(T) == 2) {
        const pf_ahead: usize = 256;
        const pf_step: usize = 32;
        const pf_guard: usize = pf_ahead + 64;
        if (src_len >= 262144) {
            while (src_len - input >= pf_guard and dst_len - output >= pf_guard) {
                const bits64 = std.mem.readInt(u64, bmp_ptr[input / 8 ..][0..8], .little);
                if (bits64 == 0) {
                    input += 64;
                    while (src_len - input >= 64 and std.mem.readInt(u64, bmp_ptr[input / 8 ..][0..8], .little) == 0) {
                        input += 64;
                    }
                } else if (bits64 == std.math.maxInt(u64)) {
                    handleValidRun(T, src_ptr, src_len, bmp_ptr, dst_ptr, &input, &output, in_place);
                } else {
                    @prefetch(src_ptr + input + pf_ahead, .{ .rw = .read, .locality = 3, .cache = .data });
                    @prefetch(src_ptr + input + pf_ahead + pf_step, .{ .rw = .read, .locality = 3, .cache = .data });
                    @prefetch(dst_ptr + output + pf_ahead, .{ .rw = .write, .locality = 3, .cache = .data });
                    @prefetch(dst_ptr + output + pf_ahead + pf_step, .{ .rw = .write, .locality = 3, .cache = .data });
                    packGroup32(T, src_ptr, dst_ptr, input, &output, @truncate(bits64));
                    packGroup32(T, src_ptr, dst_ptr, input + 32, &output, @truncate(bits64 >> 32));
                    input += 64;
                }
            }
        }
    }

    while (src_len - input >= 64 and dst_len - output >= 8) {
        const bits64 = std.mem.readInt(u64, bmp_ptr[input / 8 ..][0..8], .little);
        if (bits64 == 0) {
            input += 64;
            while (src_len - input >= 64 and std.mem.readInt(u64, bmp_ptr[input / 8 ..][0..8], .little) == 0) {
                input += 64;
            }
        } else if (bits64 == std.math.maxInt(u64)) {
            handleValidRun(T, src_ptr, src_len, bmp_ptr, dst_ptr, &input, &output, in_place);
        } else {
            if (dst_len - output < 64) {
                @branchHint(.unlikely);
                if (dst_len - output < @as(usize, @popCount(bits64)) + 8) break;
            }
            packGroup32(T, src_ptr, dst_ptr, input, &output, @truncate(bits64));
            packGroup32(T, src_ptr, dst_ptr, input + 32, &output, @truncate(bits64 >> 32));
            input += 64;
        }
    }
    return .{ .input = input, .output = output };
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
        if (src.len >= 8) {
            if (shifted != 0) {
                if (@sizeOf(T) == 1) {
                    const c: usize = @popCount(shifted);
                    compact_x86.storeSelectedNonEmptyShort(T, dst[0..c], compact_bytes.permutations[shifted], src[0..8].*);
                    output = c;
                } else {
                    output = compact_word.store(T, 8, dst, src[0..8].*, shifted);
                }
            }
        } else {
            copySelected(T, src, dst, &output, shifted);
        }
    }

    const s_src = src[head_elems..];
    const bmp = bitmap[@intFromBool(start != 0)..];
    var input: usize = 0;

    if (dst.len - output >= 8) {
        if (s_src.len >= 4096) {
            const done = compressAlignedBulk(T, s_src.ptr, s_src.len, bmp.ptr, dst.ptr, dst.len, in_place, output);
            input = done.input;
            output = done.output;
        } else if (s_src.len >= 64) {
            while (s_src.len - input >= 64 and dst.len - output >= 8) {
                const bits64 = std.mem.readInt(u64, bmp[input / 8 ..][0..8], .little);
                if (bits64 == 0) {
                    input += 64;
                } else if (bits64 == std.math.maxInt(u64)) {
                    copyRunForward(T, dst[output..][0..64], s_src[input..][0..64], in_place);
                    output += 64;
                    input += 64;
                } else {
                    if (dst.len - output < 64 and dst.len - output < @as(usize, @popCount(bits64)) + 8) break;
                    packGroup32(T, s_src.ptr, dst.ptr, input, &output, @truncate(bits64));
                    packGroup32(T, s_src.ptr, dst.ptr, input + 32, &output, @truncate(bits64 >> 32));
                    input += 64;
                }
            }
        }

        while (s_src.len - input >= 32 and dst.len - output >= 8) {
            const bits = std.mem.readInt(u32, bmp[input / 8 ..][0..4], .little);
            if (bits == 0) {
                input += 32;
            } else if (bits == 0xffffffff) {
                copyRunForward(T, dst[output..][0..32], s_src[input..][0..32], in_place);
                output += 32;
                input += 32;
            } else {
                if (dst.len - output < 32 and dst.len - output < @as(usize, @popCount(bits)) + 8) break;
                packGroup32(T, s_src.ptr, dst.ptr, input, &output, bits);
                input += 32;
            }
        }

        while (s_src.len - input >= 8 and dst.len - output >= 8) : (input += 8) {
            const mask = bmp[input / 8];
            if (mask != 0) packGroup8(T, s_src, dst, input, &output, mask);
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
    while (s_src.len - input >= 32 and output != dst.len) : (input += 32) {
        var w = std.mem.readInt(u32, bmp[input / 8 ..][0..4], .little);
        while (w != 0) {
            const lane = ctzNonZero32(w);
            w &= w - 1;
            dst[output] = s_src[input + lane];
            output += 1;
        }
    }
    while (s_src.len - input >= 8 and output != dst.len) : (input += 8) {
        const mask = bmp[input / 8];
        if (mask != 0) {
            if (@sizeOf(T) == 1) {
                const c: usize = @popCount(mask);
                compact_x86.storeSelectedNonEmptyShort(T, dst[output..][0..c], compact_bytes.permutations[mask], s_src[input..][0..8].*);
                output += c;
            } else {
                output += compact_word.store(T, 8, dst[output..], s_src[input..][0..8].*, mask);
            }
        }
    }

    if (output != dst.len) {
        copySelected(T, s_src[input..], dst, &output, bmp[input / 8] & window.tailMask());
    }
}
