//! Pure SSE2 (x86-64 baseline) forward bitmap compression across all 10 element
//! types (`u8..f64`), without SSSE3, POPCNT, or BMI.
const std = @import("std");
const bitmaps = @import("bitmap_window.zig");
const base = @import("ops/compact_baseline_x86.zig");
const scan = @import("bitmap_baseline_scan.zig");

pub fn supported(comptime T: type) bool {
    return base.supportedType(T);
}

pub const populationInline = scan.populationInline;

inline fn copySelected8(comptime T: type, src: [*]const T, dst: [*]T, output: *usize, mask: u8) void {
    var bits: u32 = mask;
    while (bits != 0) {
        const lane = base.ctzNonZero32(bits);
        bits &= bits - 1;
        dst[output.*] = src[lane];
        output.* += 1;
    }
}

inline fn copySelected32(comptime T: type, src: [*]const T, dst: [*]T, output: *usize, mask: u32) void {
    var bits = mask;
    while (bits != 0) {
        const lane = base.ctzNonZero32(bits);
        bits &= bits - 1;
        dst[output.*] = src[lane];
        output.* += 1;
    }
}

inline fn copySelected64(comptime T: type, src: [*]const T, dst: [*]T, output: *usize, mask: u64) void {
    var bits = mask;
    while (bits != 0) {
        const lane = base.ctzNonZero64(bits);
        bits &= bits - 1;
        dst[output.*] = src[lane];
        output.* += 1;
    }
}

// Byte-split exact BSF copy breaks the 64-bit dependency chain for in-place block-0 fallbacks.
inline fn copySelected64Split(comptime T: type, src: [*]const T, dst: [*]T, output: *usize, mask: u64) void {
    inline for (0..8) |i| {
        const b: u8 = @truncate(mask >> (i * 8));
        if (b != 0) copySelected8(T, src + i * 8, dst, output, b);
    }
}

inline fn packByte(comptime T: type, src: [*]const T, dst: [*]T, input: usize, output: *usize, mask: u8) void {
    if (@sizeOf(T) == 1) {
        output.* += base.storeBytes8Unmasked(T, dst + output.*, src[input..][0..8].*, mask);
    } else if (@sizeOf(T) == 2) {
        output.* += base.storeWords8Unmasked(T, dst + output.*, src[input..][0..8].*, mask);
    } else if (@sizeOf(T) == 4) {
        const lo4: u4 = @truncate(mask);
        const hi4: u4 = @truncate(mask >> 4);
        const o0 = output.*;
        const v0: @Vector(4, T) = src[input..][0..4].*;
        const v1: @Vector(4, T) = src[input + 4 ..][0..4].*;
        const c0 = base.pop4(lo4);
        dst[o0..][0..4].* = base.compressDwords4(T, v0, lo4);
        dst[o0 + c0 ..][0..4].* = base.compressDwords4(T, v1, hi4);
        output.* = o0 + c0 + base.pop4(hi4);
    } else {
        base.qword.compress8Branchless(T, src + input, dst, output, mask);
    }
}

inline fn packGroup32(comptime T: type, src: [*]const T, dst: [*]T, input: usize, output: *usize, bits: u32) void {
    if (@sizeOf(T) == 1) {
        output.* += base.storeBytes16Unmasked(T, dst + output.*, src[input..][0..16].*, @truncate(bits));
        output.* += base.storeBytes16Unmasked(T, dst + output.*, src[input + 16 ..][0..16].*, @truncate(bits >> 16));
    } else if (@sizeOf(T) == 2) {
        const v0: @Vector(8, T) = src[input..][0..8].*;
        const v1: @Vector(8, T) = src[input + 8 ..][0..8].*;
        const v2: @Vector(8, T) = src[input + 16 ..][0..8].*;
        const v3: @Vector(8, T) = src[input + 24 ..][0..8].*;
        output.* += base.storeWords8Unmasked(T, dst + output.*, v0, @truncate(bits));
        output.* += base.storeWords8Unmasked(T, dst + output.*, v1, @truncate(bits >> 8));
        output.* += base.storeWords8Unmasked(T, dst + output.*, v2, @truncate(bits >> 16));
        output.* += base.storeWords8Unmasked(T, dst + output.*, v3, @truncate(bits >> 24));
    } else if (@sizeOf(T) == 4) {
        inline for (0..4) |i| packByte(T, src, dst, input + i * 8, output, @truncate(bits >> (i * 8)));
    } else {
        base.qword.compress32Branchless(T, src + input, dst, output, bits);
    }
}

pub inline fn compressForward(comptime T: type, src: []const T, window: bitmaps.Window, dst: []T, in_place: bool) void {
    if (src.len <= 16 and window.start == 0) {
        var output: usize = 0;
        var input: usize = 0;
        while (src.len - input >= 8 and output != dst.len) : (input += 8) {
            const mask = window.bytes[input / 8];
            if (mask != 0) copySelected8(T, src.ptr + input, dst.ptr, &output, mask);
        }
        if (output != dst.len) {
            copySelected8(T, src.ptr + input, dst.ptr, &output, window.bytes[input / 8] & window.tailMask());
        }
        return;
    }
    compressForwardBulk(T, src, window, dst, in_place);
}

noinline fn compressForwardBulk(comptime T: type, src: []const T, window: bitmaps.Window, dst: []T, in_place: bool) void {
    const bitmap = window.bytes;
    const start: usize = window.start;
    var output: usize = 0;
    var head_elems: usize = 0;

    if (start != 0) {
        head_elems = @min(src.len, 8 - start);
        const mask = if (head_elems == 8 - start) bitmap[0] else bitmap[0] & window.tailMask();
        copySelected8(T, src.ptr, dst.ptr, &output, mask >> window.start);
    }

    const s_src = src[head_elems..];
    const bmp = bitmap[@intFromBool(start != 0)..];
    const end = s_src.len / 8;
    const overhang = base.storeOverhang(T);
    const sparse64_limit = switch (@sizeOf(T)) { 1 => 14, 2 => 12, 4 => 12, 8 => 14, else => unreachable };
    var input: usize = 0;

    while (s_src.len - input >= 64 and dst.len - output > 0) {
        const index = input / 8;
        const bits64 = std.mem.readInt(u64, bmp[index..][0..8], .little);
        if (bits64 == 0 or bits64 == std.math.maxInt(u64)) {
            const len = (scan.uniformEnd(bmp.ptr, index + 8, end, @truncate(bits64)) - index) * 8;
            if (bits64 != 0) {
                scan.copyRunForward(T, dst[output..][0..len], s_src[input..][0..len], in_place);
                output += len;
            }
            input += len;
        } else {
            const cnt: usize = @popCount(bits64);
            if (cnt <= sparse64_limit) {
                copySelected64(T, s_src.ptr + input, dst.ptr, &output, bits64);
                input += 64;
            } else if (comptime @sizeOf(T) == 8) {
                if (cnt <= 42) {
                    if (!in_place or (input + head_elems) - output >= cnt) {
                        base.qword.compress64BsfParallel(T, s_src.ptr + input, dst.ptr, &output, bits64, cnt);
                    } else {
                        copySelected64Split(T, s_src.ptr + input, dst.ptr, &output, bits64);
                    }
                    input += 64;
                } else {
                    if (dst.len - output < 64 and dst.len - output < cnt + 1) break;
                    if (!in_place or (input + head_elems) - output >= 64) {
                        base.qword.compress64Parallel(T, s_src.ptr + input, dst.ptr, &output, bits64, cnt);
                    } else {
                        base.qword.compress32Branchless(T, s_src.ptr + input, dst.ptr, &output, @truncate(bits64));
                        base.qword.compress32Branchless(T, s_src.ptr + input + 32, dst.ptr, &output, @truncate(bits64 >> 32));
                    }
                    input += 64;
                }
            } else {
                if (dst.len - output < 64 and dst.len - output < cnt + overhang) break;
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
            const len = (scan.uniformEnd(bmp.ptr, index + 4, end, @truncate(bits)) - index) * 8;
            if (bits != 0) {
                scan.copyRunForward(T, dst[output..][0..len], s_src[input..][0..len], in_place);
                output += len;
            }
            input += len;
        } else {
            const cnt: usize = @popCount(bits);
            const sparse32_limit = if (@sizeOf(T) == 8) 20 else 6;
            if (cnt <= sparse32_limit) {
                copySelected32(T, s_src.ptr + input, dst.ptr, &output, bits);
                input += 32;
            } else {
                if (dst.len - output < 32 and dst.len - output < cnt + overhang) break;
                packGroup32(T, s_src.ptr, dst.ptr, input, &output, bits);
                input += 32;
            }
        }
    }

    if (comptime @sizeOf(T) == 1) {
        while (s_src.len - input >= 16 and dst.len - output >= 16) : (input += 16) {
            const bits16 = std.mem.readInt(u16, bmp[input / 8 ..][0..2], .little);
            if (bits16 != 0) output += base.storeBytes16Unmasked(T, dst.ptr + output, s_src[input..][0..16].*, bits16);
        }
    }

    while (s_src.len - input >= 8 and dst.len - output >= 8) : (input += 8) {
        const mask = bmp[input / 8];
        if (mask != 0) packByte(T, s_src.ptr, dst.ptr, input, &output, mask);
    }

    while (s_src.len - input >= 64 and output != dst.len) : (input += 64) {
        const w = std.mem.readInt(u64, bmp[input / 8 ..][0..8], .little);
        if (w != 0) copySelected64(T, s_src.ptr + input, dst.ptr, &output, w);
    }
    while (s_src.len - input >= 8 and output != dst.len) : (input += 8) {
        const mask = bmp[input / 8];
        if (mask != 0) copySelected8(T, s_src.ptr + input, dst.ptr, &output, mask);
    }
    if (output != dst.len) {
        copySelected8(T, s_src.ptr + input, dst.ptr, &output, bmp[input / 8] & window.tailMask());
    }
}
