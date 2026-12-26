//! 128-bit SSSE3+POPCNT bulk backward bitmap expansion for all 10 element
//! types (`u8..f64`) on non-AVX2 x86_64 targets.
const std = @import("std");
const compact_sse = @import("ops/compact_sse_x86.zig");
const expand_x86 = @import("ops/expand_x86.zig");
const expand_word = @import("ops/expand_word_x86.zig");
const sse = @import("bitmap_sse_x86.zig");

const Bytes16 = sse.Bytes16;
const shuffleBytes128 = sse.shuffleBytes128;
const ctzNonZero32 = sse.ctzNonZero32;
const copyRunBackward = sse.copyRunBackward;

pub const supported = sse.supported;
pub const fillSlice = sse.fillSlice;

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

pub inline fn expandBackward(comptime T: type, comptime Common: type, src: []const T, bitmap: []const u8, start: usize, dst: []T, fill: T, in_place: bool) void {
    var input = src.len;
    var output = dst.len;

    while (output != 0 and input != 0 and input != output and (start + output) % 8 != 0) {
        output -= 1;
        dst[output] = Common.takeLane(T, src, &input, bitmap, start + output, fill);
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
                    const first = Common.uniformStart(bitmap, lower, end - 16, byte_pat);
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
                    const first = Common.uniformStart(bitmap, lower, end - 12, @truncate(bits));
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
        dst[output] = Common.takeLane(T, src, &input, bitmap, start + output, fill);
    }

    if (input == 0) {
        fillSlice(T, dst[0..output], fill);
    } else if (!in_place) {
        copyRunBackward(T, dst[0..output], src[0..input], false);
    }
}
