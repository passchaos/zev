const std = @import("std");
const builtin = @import("builtin");
const wide = @import("saturating_x86_wide.zig");

const llvm_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const has_neon = builtin.cpu.arch == .aarch64 and builtin.cpu.arch.endian() == .little and
    builtin.zig_backend == .stage2_llvm and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
const has_sse2 = (llvm_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse2)) or has_neon;
const has_ssse3 = (llvm_x86 and has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3)) or has_neon;
const has_sse41 = (llvm_x86 and has_ssse3 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_1)) or has_neon;
const has_sse42 = (llvm_x86 and has_sse41 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2)) or has_neon;
const has_avx2 = llvm_x86 and has_sse42 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

const U16x8 = @Vector(8, u16);
const I16x8 = @Vector(8, i16);
const U16x16 = @Vector(16, u16);
const I16x16 = @Vector(16, i16);
const I32x4 = @Vector(4, i32);
const I32x8 = @Vector(8, i32);

const loadV = wide.loadV;
const loadMask16 = wide.loadMask16;
const loadMask32 = wide.loadMask32;

pub inline fn pmaddWd128(a: I16x8, b: I16x8) I32x4 {
    if (comptime has_neon) {
        const even: @Vector(4, i32) = @shuffle(i16, a, undefined, [4]i32{ 0, 2, 4, 6 });
        const odd: @Vector(4, i32) = @shuffle(i16, a, undefined, [4]i32{ 1, 3, 5, 7 });
        const be: @Vector(4, i32) = @shuffle(i16, b, undefined, [4]i32{ 0, 2, 4, 6 });
        const bo: @Vector(4, i32) = @shuffle(i16, b, undefined, [4]i32{ 1, 3, 5, 7 });
        return (even *% be) +% (odd *% bo);
    }
    return @extern(*const fn (I16x8, I16x8) callconv(.c) I32x4, .{
        .name = "llvm.x86.sse2.pmadd.wd",
    })(a, b);
}

pub inline fn pmaddWd256(a: I16x16, b: I16x16) I32x8 {
    return @extern(*const fn (I16x16, I16x16) callconv(.c) I32x8, .{
        .name = "llvm.x86.avx2.pmadd.wd",
    })(a, b);
}

pub inline fn clampU32(comptime Acc: type, total: u32) Acc {
    if (comptime @bitSizeOf(Acc) >= 32) return total;
    return @intCast(@min(total, std.math.maxInt(Acc)));
}

pub inline fn clampU64(comptime Acc: type, total: u64) Acc {
    if (comptime Acc == u64) return total;
    return @intCast(@min(total, std.math.maxInt(Acc)));
}

pub inline fn hsumU16x16(v: U16x16) u32 {
    const bias: U16x16 = @splat(0x8000);
    const ones: I16x16 = @splat(1);
    const d = pmaddWd256(@bitCast(v ^ bias), ones);
    return @as(u32, @bitCast(@reduce(.Add, d))) +% (16 * 32768);
}

inline fn hsumU16x8(v: U16x8) u32 {
    const bias: U16x8 = @splat(0x8000);
    const ones: I16x8 = @splat(1);
    const d = pmaddWd128(@bitCast(v ^ bias), ones);
    return @as(u32, @bitCast(@reduce(.Add, d))) +% (8 * 32768);
}

// ============================================================================
// u16 -> u16 / u32 / u64
// ============================================================================

pub inline fn sumU16(comptime Acc: type, src: []const u16) Acc {
    const len = src.len;
    const ptr = src.ptr;
    if (len < 16) return sumU16ShortAcc(Acc, ptr, len);
    if (comptime Acc == u16) {
        if (comptime has_avx2) return sumU16ToU16Avx2(ptr, len);
        return sumU16ToU16Sse2(ptr, len);
    } else {
        if (comptime has_avx2) return sumU16WideAvx2(Acc, ptr, len);
        return sumU16WideSse2(Acc, ptr, len);
    }
}

// Compact branchless SWAR + 128-bit masked PMADDWD for 0..15 u16s.
inline fn sumU16ShortAcc(comptime Acc: type, ptr: [*]const u16, len: usize) Acc {
    if (len >= 8) {
        const bias: U16x8 = @splat(0x8000);
        const ones: I16x8 = @splat(1);
        var d = pmaddWd128(@bitCast(loadV(U16x8, ptr) ^ bias), ones);
        var bias_add: u32 = 8 * 32768;
        if (len > 8) {
            const v1 = loadV(U16x8, ptr + len - 8) & loadMask16(U16x8, (len - 8) * 2);
            d +%= pmaddWd128(@bitCast(v1 ^ bias), ones);
            bias_add = 16 * 32768;
        }
        return clampU32(Acc, @as(u32, @bitCast(@reduce(.Add, d))) +% bias_add);
    }
    if (len >= 4) {
        const w0: u64 = @as(*align(1) const u64, @ptrCast(ptr)).*;
        const m: u64 = 0x0000_FFFF_0000_FFFF;
        var p = (w0 & m) +% ((w0 >> 16) & m);
        if (len > 4) {
            const shift: u6 = @intCast((8 - len) * 16);
            const w1: u64 = @as(*align(1) const u64, @ptrCast(ptr + len - 4)).* >> shift;
            p +%= (w1 & m) +% ((w1 >> 16) & m);
        }
        return clampU32(Acc, @as(u32, @truncate(p)) + @as(u32, @truncate(p >> 32)));
    }
    if (len == 0) return 0;
    if (len == 1) return ptr[0];
    if (len == 2) return clampU32(Acc, @as(u32, ptr[0]) + ptr[1]);
    return clampU32(Acc, @as(u32, ptr[0]) + ptr[1] + ptr[2]);
}

inline fn sumU16ToU16Avx2(ptr: [*]const u16, len: usize) u16 {
    if (len >= 1024) return @call(.never_inline, sumU16ToU16Avx2Long, .{ ptr, len });
    var a0: U16x16 = undefined;
    var offset: usize = undefined;
    if (len >= 64) {
        a0 = loadV(U16x16, ptr);
        var a1 = loadV(U16x16, ptr + 16);
        var a2 = loadV(U16x16, ptr + 32);
        var a3 = loadV(U16x16, ptr + 48);
        offset = 64;
        while (len - offset >= 64) : (offset += 64) {
            a0 +|= loadV(U16x16, ptr + offset);
            a1 +|= loadV(U16x16, ptr + offset + 16);
            a2 +|= loadV(U16x16, ptr + offset + 32);
            a3 +|= loadV(U16x16, ptr + offset + 48);
        }
        a0 = (a0 +| a1) +| (a2 +| a3);
    } else {
        a0 = loadV(U16x16, ptr);
        offset = 16;
    }
    while (len - offset >= 16) : (offset += 16) {
        a0 +|= loadV(U16x16, ptr + offset);
    }
    const rem = len - offset;
    if (rem != 0) {
        a0 +|= loadV(U16x16, ptr + len - 16) & loadMask32(U16x16, rem * 2);
    }
    return @intCast(@min(hsumU16x16(a0), 65535));
}

fn sumU16ToU16Avx2Long(ptr: [*]const u16, len: usize) u16 {
    const ffff: U16x16 = @splat(65535);
    var a0: U16x16 = @splat(0);
    var a1: U16x16 = @splat(0);
    var a2: U16x16 = @splat(0);
    var a3: U16x16 = @splat(0);
    var offset: usize = 0;

    // Exponential early-exit probing with 3-instruction lane-0xFFFF test (vpcmpeqw + vpmovmskb).
    var probe_groups: usize = 4; // 256 u16 = 512B
    while (len - offset >= 64) {
        const groups = @min((len - offset) / 64, probe_groups);
        for (0..groups) |_| {
            a0 +|= loadV(U16x16, ptr + offset);
            a1 +|= loadV(U16x16, ptr + offset + 16);
            a2 +|= loadV(U16x16, ptr + offset + 32);
            a3 +|= loadV(U16x16, ptr + offset + 48);
            offset += 64;
        }
        if (len - offset >= 64) {
            if (@reduce(.Or, a0 == ffff)) return 65535;
            if (probe_groups <= (1 << 16)) probe_groups *= 2;
        }
    }
    var combined = (a0 +| a1) +| (a2 +| a3);
    while (len - offset >= 16) : (offset += 16) {
        combined +|= loadV(U16x16, ptr + offset);
    }
    const rem = len - offset;
    if (rem != 0) {
        combined +|= loadV(U16x16, ptr + len - 16) & loadMask32(U16x16, rem * 2);
    }
    return @intCast(@min(hsumU16x16(combined), 65535));
}

fn sumU16ToU16Sse2(ptr: [*]const u16, len: usize) u16 {
    var a0: U16x8 = @splat(0);
    var offset: usize = 0;
    if (len >= 32) {
        var a1: U16x8 = @splat(0);
        var a2: U16x8 = @splat(0);
        var a3: U16x8 = @splat(0);
        var probe_groups: usize = 16; // 512 u16 = 1024B
        while (len - offset >= 32) {
            const groups = @min((len - offset) / 32, probe_groups);
            for (0..groups) |_| {
                a0 +|= loadV(U16x8, ptr + offset);
                a1 +|= loadV(U16x8, ptr + offset + 8);
                a2 +|= loadV(U16x8, ptr + offset + 16);
                a3 +|= loadV(U16x8, ptr + offset + 24);
                offset += 32;
            }
            if (len - offset >= 32) {
                const ffff: U16x8 = @splat(65535);
                if (@reduce(.Or, a0 == ffff)) return 65535;
                if (probe_groups <= (1 << 16)) probe_groups *= 2;
            }
        }
        a0 = (a0 +| a1) +| (a2 +| a3);
    }
    while (len - offset >= 8) : (offset += 8) {
        a0 +|= loadV(U16x8, ptr + offset);
    }
    const rem = len - offset;
    if (rem != 0) {
        a0 +|= loadV(U16x8, ptr + len - 8) & loadMask16(U16x8, rem * 2);
    }
    return @intCast(@min(hsumU16x8(a0), 65535));
}

// AVX2 u16 -> u32 / u64 via biased VPMADDWD (3 ops/32B vs Highway's 5 ops/32B!).
// Compact single-pass for len <= 32768; chunked 64 KiB outer loop for len > 32768.
inline fn sumU16WideAvx2(comptime Acc: type, ptr: [*]const u16, len: usize) Acc {
    if (len > 32768) return @call(.never_inline, sumU16WideAvx2Long, .{ Acc, ptr, len });
    const bias16: U16x16 = @splat(0x8000);
    const ones16: I16x16 = @splat(1);
    var a0: I32x8 = undefined;
    var offset: usize = undefined;
    var vecs: u64 = undefined;
    if (len >= 64) {
        a0 = pmaddWd256(@bitCast(loadV(U16x16, ptr) ^ bias16), ones16);
        var a1 = pmaddWd256(@bitCast(loadV(U16x16, ptr + 16) ^ bias16), ones16);
        var a2 = pmaddWd256(@bitCast(loadV(U16x16, ptr + 32) ^ bias16), ones16);
        var a3 = pmaddWd256(@bitCast(loadV(U16x16, ptr + 48) ^ bias16), ones16);
        offset = 64;
        while (len - offset >= 64) : (offset += 64) {
            a0 +%= pmaddWd256(@bitCast(loadV(U16x16, ptr + offset) ^ bias16), ones16);
            a1 +%= pmaddWd256(@bitCast(loadV(U16x16, ptr + offset + 16) ^ bias16), ones16);
            a2 +%= pmaddWd256(@bitCast(loadV(U16x16, ptr + offset + 32) ^ bias16), ones16);
            a3 +%= pmaddWd256(@bitCast(loadV(U16x16, ptr + offset + 48) ^ bias16), ones16);
        }
        a0 = (a0 +% a1) +% (a2 +% a3);
        vecs = offset >> 4;
    } else {
        a0 = pmaddWd256(@bitCast(loadV(U16x16, ptr) ^ bias16), ones16);
        offset = 16;
        vecs = 1;
    }
    while (len - offset >= 16) : (offset += 16) {
        a0 +%= pmaddWd256(@bitCast(loadV(U16x16, ptr + offset) ^ bias16), ones16);
        vecs += 1;
    }
    const rem = len - offset;
    if (rem != 0) {
        const v = loadV(U16x16, ptr + len - 16) & loadMask32(U16x16, rem * 2);
        a0 +%= pmaddWd256(@bitCast(v ^ bias16), ones16);
        vecs += 1;
    }
    const signed_part: i64 = @reduce(.Add, a0);
    const total_u64: u64 = @as(u64, @bitCast(signed_part)) +% (vecs << 19);
    return @intCast(total_u64);
}

fn sumU16WideAvx2Long(comptime Acc: type, ptr: [*]const u16, len: usize) Acc {
    const bias16: U16x16 = @splat(0x8000);
    const ones16: I16x16 = @splat(1);
    var total_u64: u64 = 0;
    var offset: usize = 0;

    while (len - offset >= 64) {
        var a0: I32x8 = @splat(0);
        var a1: I32x8 = @splat(0);
        var a2: I32x8 = @splat(0);
        var a3: I32x8 = @splat(0);
        const groups = @min((len - offset) / 64, 512);
        for (0..groups) |_| {
            a0 +%= pmaddWd256(@bitCast(loadV(U16x16, ptr + offset) ^ bias16), ones16);
            a1 +%= pmaddWd256(@bitCast(loadV(U16x16, ptr + offset + 16) ^ bias16), ones16);
            a2 +%= pmaddWd256(@bitCast(loadV(U16x16, ptr + offset + 32) ^ bias16), ones16);
            a3 +%= pmaddWd256(@bitCast(loadV(U16x16, ptr + offset + 48) ^ bias16), ones16);
            offset += 64;
        }
        const combined = (a0 +% a1) +% (a2 +% a3);
        const signed_part: i64 = @reduce(.Add, combined);
        const chunk_u64: u64 = @as(u64, @bitCast(signed_part)) +% (@as(u64, groups) << 21);
        total_u64 +|= chunk_u64;
        if (comptime Acc == u32) {
            if (total_u64 >= std.math.maxInt(u32)) return std.math.maxInt(u32);
        } else {
            if (total_u64 == std.math.maxInt(u64)) return std.math.maxInt(u64);
        }
    }

    var tail: I32x8 = @splat(0);
    var tail_vecs: u64 = 0;
    while (len - offset >= 16) : (offset += 16) {
        tail +%= pmaddWd256(@bitCast(loadV(U16x16, ptr + offset) ^ bias16), ones16);
        tail_vecs += 1;
    }
    const rem = len - offset;
    if (rem != 0) {
        const v = loadV(U16x16, ptr + len - 16) & loadMask32(U16x16, rem * 2);
        tail +%= pmaddWd256(@bitCast(v ^ bias16), ones16);
        tail_vecs += 1;
    }
    if (tail_vecs != 0) {
        const signed_tail: i64 = @reduce(.Add, tail);
        total_u64 +|= @as(u64, @bitCast(signed_tail)) +% (tail_vecs << 19);
    }
    return clampU64(Acc, total_u64);
}

fn sumU16WideSse2(comptime Acc: type, ptr: [*]const u16, len: usize) Acc {
    const bias8: U16x8 = @splat(0x8000);
    const ones8: I16x8 = @splat(1);
    var total_u64: u64 = 0;
    var offset: usize = 0;

    while (len - offset >= 32) {
        var a0: I32x4 = @splat(0);
        var a1: I32x4 = @splat(0);
        var a2: I32x4 = @splat(0);
        var a3: I32x4 = @splat(0);
        const groups = @min((len - offset) / 32, 1024);
        for (0..groups) |_| {
            a0 +%= pmaddWd128(@bitCast(loadV(U16x8, ptr + offset) ^ bias8), ones8);
            a1 +%= pmaddWd128(@bitCast(loadV(U16x8, ptr + offset + 8) ^ bias8), ones8);
            a2 +%= pmaddWd128(@bitCast(loadV(U16x8, ptr + offset + 16) ^ bias8), ones8);
            a3 +%= pmaddWd128(@bitCast(loadV(U16x8, ptr + offset + 24) ^ bias8), ones8);
            offset += 32;
        }
        const combined = (a0 +% a1) +% (a2 +% a3);
        const signed_part: i64 = @reduce(.Add, combined);
        total_u64 +|= @as(u64, @bitCast(signed_part)) +% (@as(u64, groups) << 20);
        if (comptime Acc == u32) {
            if (total_u64 >= std.math.maxInt(u32)) return std.math.maxInt(u32);
        } else {
            if (total_u64 == std.math.maxInt(u64)) return std.math.maxInt(u64);
        }
    }

    var tail: I32x4 = @splat(0);
    var tail_vecs: u64 = 0;
    while (len - offset >= 8) : (offset += 8) {
        tail +%= pmaddWd128(@bitCast(loadV(U16x8, ptr + offset) ^ bias8), ones8);
        tail_vecs += 1;
    }
    const rem = len - offset;
    if (rem != 0) {
        const v = loadV(U16x8, ptr + len - 8) & loadMask16(U16x8, rem * 2);
        tail +%= pmaddWd128(@bitCast(v ^ bias8), ones8);
        tail_vecs += 1;
    }
    if (tail_vecs != 0) {
        const signed_tail: i64 = @reduce(.Add, tail);
        total_u64 +|= @as(u64, @bitCast(signed_tail)) +% (tail_vecs << 18);
    }
    return clampU64(Acc, total_u64);
}
