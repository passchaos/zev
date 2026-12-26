//! Pure SSE2 (x86-64 baseline) backward bitmap expansion across all 10 element
//! types (`u8..f64`), without SSSE3, POPCNT, or BMI.
const std = @import("std");
const base = @import("ops/compact_baseline_x86.zig");
const scan = @import("bitmap_baseline_scan.zig");
const common = @import("bitmap_expand.zig");

pub fn supported(comptime T: type) bool {
    return base.supportedType(T);
}

pub const fillSlice = scan.fillSlice;
pub const matchesPopulationLarge = scan.matchesPopulationLarge;

inline fn writeUniform(comptime T: type, src: []const T, dst: []T, input: *usize, output: *usize, len: usize, is_null: bool, fill: T, in_place: bool) void {
    output.* -= len;
    if (is_null) {
        scan.fillSlice(T, dst[output.*..][0..len], fill);
    } else {
        input.* -= len;
        scan.copyRunBackward(T, dst[output.*..][0..len], src[input.*..][0..len], in_place);
    }
}

inline fn expandByte(comptime T: type, src: [*]const T, dst: [*]T, input: *usize, output: *usize, byte: u8, fill: T) void {
    if (@sizeOf(T) == 1) {
        output.* -= 8;
        const vals: u64 = @as(*align(1) const u64, @ptrCast(src + (input.* - 8))).*;
        input.* -= base.pop8(byte);
        dst[output.*..][0..8].* = base.expandSuffixBytes8(T, vals, byte, fill);
    } else if (@sizeOf(T) == 2) {
        const hi4: u4 = @truncate(byte >> 4);
        const c_hi = base.pop4(hi4);
        const inp = input.*;
        const out = output.* - 8;
        const hi_v: @Vector(4, T) = src[inp - 4 ..][0..4].*;
        const lo_v: @Vector(4, T) = src[inp - c_hi - 4 ..][0..4].*;
        dst[out..][0..8].* = base.expandSuffixWords8(T, lo_v, hi_v, byte, fill);
        output.* = out;
        input.* = inp - c_hi - base.pop4(@truncate(byte));
    } else if (@sizeOf(T) == 4) {
        const lo4: u4 = @truncate(byte);
        const hi4: u4 = @truncate(byte >> 4);
        const c_hi = base.pop4(hi4);
        const inp = input.*;
        const out = output.* - 8;
        const d_hi: @Vector(4, T) = src[inp - 4 ..][0..4].*;
        const d_lo: @Vector(4, T) = src[inp - c_hi - 4 ..][0..4].*;
        dst[out + 4 ..][0..4].* = base.expandSuffixDwords4(T, d_hi, hi4, fill);
        dst[out..][0..4].* = base.expandSuffixDwords4(T, d_lo, lo4, fill);
        output.* = out;
        input.* = inp - c_hi - base.pop4(lo4);
    } else {
        base.qword.expand8Branchless(T, src, dst, input, output, byte, fill);
    }
}

inline fn expandSparse32(comptime T: type, src: [*]const T, dst: [*]T, input: *usize, output: *usize, bits: u32, count: usize, fill: T) void {
    const out = output.* - 32;
    const base_in = input.* - count;
    var vals: [8]T = undefined;
    var idx: usize = 0;
    while (idx < count) : (idx += 1) {
        vals[idx] = src[base_in + idx];
        idx = asm (""
            : [o] "=r" (-> usize),
            : [i] "0" (idx),
        );
    }
    const W = 16 / @sizeOf(T);
    const splat16: @Vector(W, T) = @splat(fill);
    inline for (0..(32 / W)) |k| dst[out + k * W ..][0..W].* = splat16;
    var m = bits;
    var k: usize = 0;
    while (m != 0) : (k += 1) {
        const lane = base.ctzNonZero32(m);
        m &= m - 1;
        dst[out + lane] = vals[k];
    }
    output.* = out;
    input.* = base_in;
}

inline fn expandGroup32(comptime T: type, src: [*]const T, dst: [*]T, input: *usize, output: *usize, bits: u32, fill: T) void {
    const count32: usize = @popCount(bits);
    const sparse_limit = switch (@sizeOf(T)) { 1 => 6, 2 => 5, 4 => 5, 8 => 5, else => unreachable };
    if (count32 <= sparse_limit) {
        expandSparse32(T, src, dst, input, output, bits, count32, fill);
        return;
    }
    if (@sizeOf(T) == 1) {
        const b0: u8 = @truncate(bits);
        const b1: u8 = @truncate(bits >> 8);
        const b2: u8 = @truncate(bits >> 16);
        const b3: u8 = @truncate(bits >> 24);
        const c3 = base.pop8(b3);
        const c2 = base.pop8(b2);
        const c1 = base.pop8(b1);
        const inp = input.*;
        const out = output.* - 32;
        const v3: u64 = @as(*align(1) const u64, @ptrCast(@as([*]const u8, @ptrCast(src + (inp - 8))))).*;
        const v2: u64 = @as(*align(1) const u64, @ptrCast(@as([*]const u8, @ptrCast(src + (inp - c3 - 8))))).*;
        const v1: u64 = @as(*align(1) const u64, @ptrCast(@as([*]const u8, @ptrCast(src + (inp - c3 - c2 - 8))))).*;
        const v0: u64 = @as(*align(1) const u64, @ptrCast(@as([*]const u8, @ptrCast(src + (inp - c3 - c2 - c1 - 8))))).*;
        dst[out + 16 ..][0..16].* = base.expandSuffixBytes16(T, v2, v3, b2, b3, fill);
        dst[out..][0..16].* = base.expandSuffixBytes16(T, v0, v1, b0, b1, fill);
        output.* = out;
        input.* = inp - count32;
    } else if (@sizeOf(T) == 8) {
        base.qword.expand32Branchless(T, src, dst, input, output, bits, fill);
    } else {
        inline for (0..4) |i| expandByte(T, src, dst, input, output, @truncate(bits >> (24 - i * 8)), fill);
    }
}

pub inline fn expandBackward(comptime T: type, src: []const T, bitmap: []const u8, start: usize, dst: []T, fill: T, in_place: bool) void {
    if (dst.len <= 16) {
        var input = src.len;
        var output = dst.len;
        while (output != 0 and input != 0 and input != output) {
            output -= 1;
            dst[output] = common.takeLane(T, src, &input, bitmap, start + output, fill);
        }
        if (input == 0) {
            for (dst[0..output]) |*slot| slot.* = fill;
        } else if (!in_place) {
            @memcpy(dst[0..output], src[0..input]);
        }
        return;
    }
    expandBackwardBulk(T, src, bitmap, start, dst, fill, in_place);
}

noinline fn expandBackwardBulk(comptime T: type, src: []const T, bitmap: []const u8, start: usize, dst: []T, fill: T, in_place: bool) void {
    var input = src.len;
    var output = dst.len;

    while (output != 0 and input != 0 and input != output and (start + output) % 8 != 0) {
        output -= 1;
        dst[output] = common.takeLane(T, src, &input, bitmap, start + output, fill);
    }

    while (output >= 64 and input >= 64 and input != output) {
        const end = (start + output) / 8;
        const bits64 = std.mem.readInt(u64, bitmap[end - 8 ..][0..8], .little);
        if (bits64 == 0 or bits64 == std.math.maxInt(u64)) {
            const lower = end - output / 8;
            const is_null = bits64 == 0;
            const byte_pat: u8 = @truncate(bits64);
            if (end - lower >= 16 and std.mem.readInt(u64, bitmap[end - 16 ..][0..8], .little) == bits64) {
                const first = scan.uniformStart(bitmap, lower, end - 16, byte_pat);
                writeUniform(T, src, dst, &input, &output, (end - first) * 8, is_null, fill, in_place);
            } else {
                writeUniform(T, src, dst, &input, &output, 64, is_null, fill, in_place);
            }
        } else if (comptime @sizeOf(T) == 8) {
            if (@popCount(bits64) <= 10) {
                expandGroup32(T, src.ptr, dst.ptr, &input, &output, @truncate(bits64 >> 32), fill);
                expandGroup32(T, src.ptr, dst.ptr, &input, &output, @truncate(bits64), fill);
            } else if (!in_place or output - input >= 64) {
                base.qword.expand64Parallel(T, src.ptr, dst.ptr, &input, &output, bits64, fill);
            } else {
                base.qword.expand32Branchless(T, src.ptr, dst.ptr, &input, &output, @truncate(bits64 >> 32), fill);
                base.qword.expand32Branchless(T, src.ptr, dst.ptr, &input, &output, @truncate(bits64), fill);
            }
        } else {
            expandGroup32(T, src.ptr, dst.ptr, &input, &output, @truncate(bits64 >> 32), fill);
            expandGroup32(T, src.ptr, dst.ptr, &input, &output, @truncate(bits64), fill);
        }
    }

    while (output >= 32 and input >= 32 and input != output) {
        const end = (start + output) / 8;
        const bits = std.mem.readInt(u32, bitmap[end - 4 ..][0..4], .little);
        if (bits == 0 or bits == 0xffffffff) {
            const is_null = bits == 0;
            const lower = end - output / 8;
            const pattern: u64 = if (is_null) 0 else std.math.maxInt(u64);
            if (end - lower >= 12 and std.mem.readInt(u64, bitmap[end - 12 ..][0..8], .little) == pattern) {
                const first = scan.uniformStart(bitmap, lower, end - 12, @truncate(bits));
                writeUniform(T, src, dst, &input, &output, (end - first) * 8, is_null, fill, in_place);
                continue;
            }
            writeUniform(T, src, dst, &input, &output, 32, is_null, fill, in_place);
        } else {
            expandGroup32(T, src.ptr, dst.ptr, &input, &output, bits, fill);
        }
    }

    while (output >= 32 and input != 0 and input != output) {
        const end = (start + output) / 8;
        const bits = std.mem.readInt(u32, bitmap[end - 4 ..][0..4], .little);
        if (bits == 0) {
            output -= 32;
            scan.fillSlice(T, dst[output..][0..32], fill);
        } else break;
    }

    while (output >= 8 and input >= 8 and input != output) {
        expandByte(T, src.ptr, dst.ptr, &input, &output, bitmap[(start + output - 8) / 8], fill);
    }

    while (output >= 8 and input != 0 and input != output) {
        const byte = bitmap[(start + output - 8) / 8];
        if (byte == 0) {
            output -= 8;
            dst[output..][0..8].* = @splat(fill);
        } else if (comptime @sizeOf(T) == 1) {
            output -= 8;
            const cnt = base.pop8(byte);
            input -= cnt;
            const raw = base.readSmallBytes(@ptrCast(src.ptr + input), cnt);
            dst[output..][0..8].* = base.expandSuffixBytes8(T, raw << @intCast((8 - cnt) * 8), byte, fill);
        } else {
            var j: usize = 8;
            while (j > 0) {
                j -= 1;
                output -= 1;
                dst[output] = common.takeLane(T, src, &input, bitmap, start + output, fill);
            }
        }
    }

    while (output != 0 and input != 0 and input != output) {
        output -= 1;
        dst[output] = common.takeLane(T, src, &input, bitmap, start + output, fill);
    }

    if (input == 0) {
        scan.fillSlice(T, dst[0..output], fill);
    } else if (!in_place) {
        scan.copyRunBackward(T, dst[0..output], src[0..input], false);
    }
}
