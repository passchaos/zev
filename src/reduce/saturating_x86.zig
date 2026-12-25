const std = @import("std");
const builtin = @import("builtin");
const wide = @import("saturating_x86_wide.zig");

const llvm_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const has_sse2 = llvm_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
const has_ssse3 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3);
const has_sse41 = has_ssse3 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_1);
const has_sse42 = has_sse41 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2);
const has_avx2 = has_sse42 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

pub const supported = has_sse2;

const U8x16 = @Vector(16, u8);
const U8x32 = @Vector(32, u8);
const I8x32 = @Vector(32, i8);
const U16x8 = @Vector(8, u16);
const I16x8 = @Vector(8, i16);
const U16x16 = @Vector(16, u16);
const I16x16 = @Vector(16, i16);
const I32x4 = @Vector(4, i32);
const I32x8 = @Vector(8, i32);
const U64x2 = @Vector(2, u64);
const U64x4 = @Vector(4, u64);

const loadV = wide.loadV;
const loadMask16 = wide.loadMask16;
const loadMask32 = wide.loadMask32;

inline fn psadBw128(zero: U8x16, value: U8x16) U64x2 {
    return @extern(*const fn (U8x16, U8x16) callconv(.c) U64x2, .{
        .name = "llvm.x86.sse2.psad.bw",
    })(zero, value);
}

inline fn psadBw256(zero: U8x32, value: U8x32) U64x4 {
    return @extern(*const fn (U8x32, U8x32) callconv(.c) U64x4, .{
        .name = "llvm.x86.avx2.psad.bw",
    })(zero, value);
}

inline fn pmaddUbSw256(a: U8x32, b: I8x32) I16x16 {
    return @extern(*const fn (U8x32, I8x32) callconv(.c) I16x16, .{
        .name = "llvm.x86.avx2.pmadd.ub.sw",
    })(a, b);
}

inline fn pmaddWd128(a: I16x8, b: I16x8) I32x4 {
    return @extern(*const fn (I16x8, I16x8) callconv(.c) I32x4, .{
        .name = "llvm.x86.sse2.pmadd.wd",
    })(a, b);
}

inline fn pmaddWd256(a: I16x16, b: I16x16) I32x8 {
    return @extern(*const fn (I16x16, I16x16) callconv(.c) I32x8, .{
        .name = "llvm.x86.avx2.pmadd.wd",
    })(a, b);
}

inline fn clampU32(comptime Acc: type, total: u32) Acc {
    if (comptime @bitSizeOf(Acc) >= 32) return total;
    return @intCast(@min(total, std.math.maxInt(Acc)));
}

inline fn clampU64(comptime Acc: type, total: u64) Acc {
    if (comptime Acc == u64) return total;
    return @intCast(@min(total, std.math.maxInt(Acc)));
}

pub inline fn sum(comptime T: type, comptime Acc: type, src: []const T) Acc {
    return switch (T) {
        u8 => sumU8(Acc, src),
        u16 => sumU16(Acc, src),
        u32 => wide.sumU32(Acc, src),
        u64 => wide.sumU64(src),
        else => unreachable,
    };
}

// ============================================================================
// u8 -> u8 / u16 / u32 / u64
// ============================================================================

inline fn sumU8(comptime Acc: type, src: []const u8) Acc {
    const len = src.len;
    const ptr = src.ptr;
    if (len < 32) return sumU8ShortAcc(Acc, ptr, len);
    if (comptime Acc == u8) {
        if (comptime has_avx2) return sumU8ToU8Avx2(ptr, len);
        return sumU8ToU8Sse2(ptr, len);
    } else if (comptime Acc == u16) {
        if (comptime has_avx2) return sumU8ToU16Avx2(ptr, len);
        return sumU8WideSse2(u16, ptr, len);
    } else {
        if (comptime has_avx2) return sumU8WideAvx2(Acc, ptr, len);
        return sumU8WideSse2(Acc, ptr, len);
    }
}

// Compact branchless SWAR + 128-bit masked PSADBW for 0..31 bytes (pure SSE2/GPR,
// zero YMM instructions, zero vzeroupper, 100% guard-page safe).
inline fn sumU8ShortAcc(comptime Acc: type, ptr: [*]const u8, len: usize) Acc {
    if (len >= 16) {
        const zero: U8x16 = @splat(0);
        var s = psadBw128(zero, loadV(U8x16, ptr));
        if (len > 16) {
            const v1 = loadV(U8x16, ptr + len - 16) & loadMask16(U8x16, len - 16);
            s +%= psadBw128(zero, v1);
        }
        return clampU32(Acc, @truncate(@reduce(.Add, s)));
    }
    if (len >= 8) {
        const w0: u64 = @as(*align(1) const u64, @ptrCast(ptr)).*;
        const m: u64 = 0x00FF_00FF_00FF_00FF;
        var p = (w0 & m) +% ((w0 >> 8) & m);
        if (len > 8) {
            const shift: u6 = @intCast((16 - len) * 8);
            const w1: u64 = @as(*align(1) const u64, @ptrCast(ptr + len - 8)).* >> shift;
            p +%= (w1 & m) +% ((w1 >> 8) & m);
        }
        return clampU32(Acc, @intCast((p *% 0x0001_0001_0001_0001) >> 48));
    }
    if (len == 0) return 0;
    if (len == 1) return ptr[0];
    var total: u32 = @as(u32, ptr[0]) + ptr[1];
    if (len >= 4) {
        total += @as(u32, ptr[2]) + ptr[3];
        if (len >= 6) {
            total += @as(u32, ptr[4]) + ptr[5];
            if (len == 7) total += ptr[6];
        } else if (len == 5) {
            total += ptr[4];
        }
    } else if (len == 3) {
        total += ptr[2];
    }
    return clampU32(Acc, total);
}

inline fn hsumU16x16(v: U16x16) u32 {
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

// Compact AVX2 VPSADBW path for 32..2047 bytes (direct 4-way load init).
inline fn sumU8PsadMedAvx2(ptr: [*]const u8, len: usize) u64 {
    const zero: U8x32 = @splat(0);
    var a0: U64x4 = undefined;
    var offset: usize = undefined;
    if (len >= 128) {
        a0 = psadBw256(zero, loadV(U8x32, ptr));
        var a1 = psadBw256(zero, loadV(U8x32, ptr + 32));
        var a2 = psadBw256(zero, loadV(U8x32, ptr + 64));
        var a3 = psadBw256(zero, loadV(U8x32, ptr + 96));
        offset = 128;
        while (len - offset >= 128) : (offset += 128) {
            a0 +%= psadBw256(zero, loadV(U8x32, ptr + offset));
            a1 +%= psadBw256(zero, loadV(U8x32, ptr + offset + 32));
            a2 +%= psadBw256(zero, loadV(U8x32, ptr + offset + 64));
            a3 +%= psadBw256(zero, loadV(U8x32, ptr + offset + 96));
        }
        a0 = (a0 +% a1) +% (a2 +% a3);
    } else {
        a0 = psadBw256(zero, loadV(U8x32, ptr));
        offset = 32;
    }
    while (len - offset >= 32) : (offset += 32) {
        a0 +%= psadBw256(zero, loadV(U8x32, ptr + offset));
    }
    const rem = len - offset;
    if (rem != 0) {
        a0 +%= psadBw256(zero, loadV(U8x32, ptr + len - 32) & loadMask32(U8x32, rem));
    }
    return @reduce(.Add, a0);
}

inline fn sumU8ToU8Avx2(ptr: [*]const u8, len: usize) u8 {
    if (len >= 2048) return @call(.never_inline, sumU8ToU8Avx2Long, .{ ptr, len });
    const zero: U8x32 = @splat(0);
    var a0: U8x32 = undefined;
    var offset: usize = undefined;
    if (len >= 128) {
        a0 = loadV(U8x32, ptr);
        var a1 = loadV(U8x32, ptr + 32);
        var a2 = loadV(U8x32, ptr + 64);
        var a3 = loadV(U8x32, ptr + 96);
        offset = 128;
        while (len - offset >= 128) : (offset += 128) {
            a0 +|= loadV(U8x32, ptr + offset);
            a1 +|= loadV(U8x32, ptr + offset + 32);
            a2 +|= loadV(U8x32, ptr + offset + 64);
            a3 +|= loadV(U8x32, ptr + offset + 96);
        }
        a0 = (a0 +| a1) +| (a2 +| a3);
    } else {
        a0 = loadV(U8x32, ptr);
        offset = 32;
    }
    while (len - offset >= 32) : (offset += 32) {
        a0 +|= loadV(U8x32, ptr + offset);
    }
    const rem = len - offset;
    if (rem != 0) {
        a0 +|= loadV(U8x32, ptr + len - 32) & loadMask32(U8x32, rem);
    }
    const total: u64 = @reduce(.Add, psadBw256(zero, a0));
    return @intCast(@min(total, 255));
}

fn sumU8ToU8Avx2Long(ptr: [*]const u8, len: usize) u8 {
    const zero: U8x32 = @splat(0);
    const ff: U8x32 = @splat(255);
    var a0: U8x32 = @splat(0);
    var a1: U8x32 = @splat(0);
    var a2: U8x32 = @splat(0);
    var a3: U8x32 = @splat(0);
    var offset: usize = 0;

    // Exponential early-exit probing with 3-instruction lane-0xFF test (vpcmpeqb + vpmovmskb).
    var probe_groups: usize = 8; // 1024B
    while (len - offset >= 128) {
        const groups = @min((len - offset) / 128, probe_groups);
        for (0..groups) |_| {
            a0 +|= loadV(U8x32, ptr + offset);
            a1 +|= loadV(U8x32, ptr + offset + 32);
            a2 +|= loadV(U8x32, ptr + offset + 64);
            a3 +|= loadV(U8x32, ptr + offset + 96);
            offset += 128;
        }
        if (len - offset >= 128) {
            if (@reduce(.Or, a0 == ff)) return 255;
            if (probe_groups <= (1 << 16)) probe_groups *= 2;
        }
    }
    var combined = (a0 +| a1) +| (a2 +| a3);
    while (len - offset >= 32) : (offset += 32) {
        combined +|= loadV(U8x32, ptr + offset);
    }
    const rem = len - offset;
    if (rem != 0) {
        combined +|= loadV(U8x32, ptr + len - 32) & loadMask32(U8x32, rem);
    }
    const total: u64 = @reduce(.Add, psadBw256(zero, combined));
    return @intCast(@min(total, 255));
}

fn sumU8ToU8Sse2(ptr: [*]const u8, len: usize) u8 {
    var a0: U8x16 = @splat(0);
    var offset: usize = 0;
    if (len >= 64) {
        var a1: U8x16 = @splat(0);
        var a2: U8x16 = @splat(0);
        var a3: U8x16 = @splat(0);
        var probe_groups: usize = 16; // 1024B
        while (len - offset >= 64) {
            const groups = @min((len - offset) / 64, probe_groups);
            for (0..groups) |_| {
                a0 +|= loadV(U8x16, ptr + offset);
                a1 +|= loadV(U8x16, ptr + offset + 16);
                a2 +|= loadV(U8x16, ptr + offset + 32);
                a3 +|= loadV(U8x16, ptr + offset + 48);
                offset += 64;
            }
            if (len - offset >= 64) {
                const ff: U8x16 = @splat(255);
                if (@reduce(.Or, a0 == ff)) return 255;
                if (probe_groups <= (1 << 16)) probe_groups *= 2;
            }
        }
        a0 = (a0 +| a1) +| (a2 +| a3);
    }
    while (len - offset >= 16) : (offset += 16) {
        a0 +|= loadV(U8x16, ptr + offset);
    }
    const rem = len - offset;
    if (rem != 0) {
        a0 +|= loadV(U8x16, ptr + len - 16) & loadMask16(U8x16, rem);
    }
    const zero: U8x16 = @splat(0);
    const total: u64 = @reduce(.Add, psadBw128(zero, a0));
    return @intCast(@min(total, 255));
}

// AVX2 u8 -> u16:
// - 32..2047 bytes: flat 4-way VPSADBW + clamp.
// - >= 2048 bytes: 2x-unrolled VPMADDUBSW + VPADDUSW (48 B/cycle on P-core, no flush)
//   with exponential early-exit probing starting at 1024B.
inline fn sumU8ToU16Avx2(ptr: [*]const u8, len: usize) u16 {
    if (len >= 2048) return @call(.never_inline, sumU8ToU16Avx2Long, .{ ptr, len });
    return clampU64(u16, sumU8PsadMedAvx2(ptr, len));
}

fn sumU8ToU16Avx2Long(ptr: [*]const u8, len: usize) u16 {
    const ones_i8: I8x32 = @splat(1);
    var a0: U16x16 = @splat(0);
    var a1: U16x16 = @splat(0);
    var a2: U16x16 = @splat(0);
    var a3: U16x16 = @splat(0);
    var offset: usize = 0;
    var probe_pairs: usize = 4; // 4 * 256B = 1024B
    while (len - offset >= 256) {
        const pairs = @min((len - offset) / 256, probe_pairs);
        for (0..pairs) |_| {
            a0 +|= @as(U16x16, @bitCast(pmaddUbSw256(loadV(U8x32, ptr + offset), ones_i8)));
            a1 +|= @as(U16x16, @bitCast(pmaddUbSw256(loadV(U8x32, ptr + offset + 32), ones_i8)));
            a2 +|= @as(U16x16, @bitCast(pmaddUbSw256(loadV(U8x32, ptr + offset + 64), ones_i8)));
            a3 +|= @as(U16x16, @bitCast(pmaddUbSw256(loadV(U8x32, ptr + offset + 96), ones_i8)));
            a0 +|= @as(U16x16, @bitCast(pmaddUbSw256(loadV(U8x32, ptr + offset + 128), ones_i8)));
            a1 +|= @as(U16x16, @bitCast(pmaddUbSw256(loadV(U8x32, ptr + offset + 160), ones_i8)));
            a2 +|= @as(U16x16, @bitCast(pmaddUbSw256(loadV(U8x32, ptr + offset + 192), ones_i8)));
            a3 +|= @as(U16x16, @bitCast(pmaddUbSw256(loadV(U8x32, ptr + offset + 224), ones_i8)));
            offset += 256;
        }
        if (len - offset >= 256) {
            const c = (a0 +| a1) +| (a2 +| a3);
            if (hsumU16x16(c) >= 65535) return 65535;
            if (probe_pairs <= (1 << 16)) probe_pairs *= 2;
        }
    }
    var combined = (a0 +| a1) +| (a2 +| a3);
    while (len - offset >= 32) : (offset += 32) {
        combined +|= @as(U16x16, @bitCast(pmaddUbSw256(loadV(U8x32, ptr + offset), ones_i8)));
    }
    const rem = len - offset;
    if (rem != 0) {
        const tail = loadV(U8x32, ptr + len - 32) & loadMask32(U8x32, rem);
        combined +|= @as(U16x16, @bitCast(pmaddUbSw256(tail, ones_i8)));
    }
    return @intCast(@min(hsumU16x16(combined), 65535));
}

// AVX2 u8 -> u32 / u64:
// - 32..2047 bytes: flat 4-way VPSADBW + masked 32B tail.
// - >= 2048 bytes: VPMADDUBSW (48 B/cycle on P-core vs 32 B/cycle for Highway's VPSADBW).
inline fn sumU8WideAvx2(comptime Acc: type, ptr: [*]const u8, len: usize) Acc {
    if (len >= 2048) return @call(.never_inline, sumU8WideAvx2Long, .{ Acc, ptr, len });
    return @intCast(sumU8PsadMedAvx2(ptr, len));
}

fn sumU8WideAvx2Long(comptime Acc: type, ptr: [*]const u8, len: usize) Acc {
    const ones_i8: I8x32 = @splat(1);
    const ones_i16: I16x16 = @splat(1);
    const bias_u16: U16x16 = @splat(0x8000);
    var total_u64: u64 = 0;
    var offset: usize = 0;

    while (len - offset >= 128) {
        var outer32: I32x8 = @splat(0);
        var flushes: u64 = 0;
        var blocks_left: usize = 512;
        while (blocks_left > 0 and len - offset >= 128) : (blocks_left -= 1) {
            var acc: [4]U16x16 = @splat(@splat(0));
            const iters = @min((len - offset) / 128, 128);
            for (0..iters) |_| {
                inline for (0..4) |i| {
                    const v = loadV(U8x32, ptr + offset + i * 32);
                    acc[i] +%= @as(U16x16, @bitCast(pmaddUbSw256(v, ones_i8)));
                }
                offset += 128;
            }
            const s0 = pmaddWd256(@bitCast(acc[0] ^ bias_u16), ones_i16);
            const s1 = pmaddWd256(@bitCast(acc[1] ^ bias_u16), ones_i16);
            const s2 = pmaddWd256(@bitCast(acc[2] ^ bias_u16), ones_i16);
            const s3 = pmaddWd256(@bitCast(acc[3] ^ bias_u16), ones_i16);
            outer32 +%= (s0 +% s1) +% (s2 +% s3);
            flushes += 1;
        }
        const signed_part: i64 = @reduce(.Add, outer32);
        const chunk_u64: u64 = @as(u64, @bitCast(signed_part)) +% (flushes << 21);
        total_u64 +|= chunk_u64;
        if (comptime Acc == u32) {
            if (total_u64 >= std.math.maxInt(u32)) return std.math.maxInt(u32);
        }
    }

    const zero: U8x32 = @splat(0);
    var tail: U64x4 = @splat(0);
    while (len - offset >= 32) : (offset += 32) {
        tail +%= psadBw256(zero, loadV(U8x32, ptr + offset));
    }
    const rem = len - offset;
    if (rem != 0) {
        tail +%= psadBw256(zero, loadV(U8x32, ptr + len - 32) & loadMask32(U8x32, rem));
    }
    total_u64 +|= @reduce(.Add, tail);
    return clampU64(Acc, total_u64);
}

fn sumU8WideSse2(comptime Acc: type, ptr: [*]const u8, len: usize) Acc {
    const zero: U8x16 = @splat(0);
    var a0: U64x2 = @splat(0);
    var offset: usize = 0;
    if (len >= 64) {
        var a1: U64x2 = @splat(0);
        var a2: U64x2 = @splat(0);
        var a3: U64x2 = @splat(0);
        var probe_groups: usize = 16; // 1024B
        while (len - offset >= 64) {
            const groups = @min((len - offset) / 64, probe_groups);
            for (0..groups) |_| {
                a0 +%= psadBw128(zero, loadV(U8x16, ptr + offset));
                a1 +%= psadBw128(zero, loadV(U8x16, ptr + offset + 16));
                a2 +%= psadBw128(zero, loadV(U8x16, ptr + offset + 32));
                a3 +%= psadBw128(zero, loadV(U8x16, ptr + offset + 48));
                offset += 64;
            }
            if (comptime Acc == u16) {
                if (len - offset >= 64) {
                    if (@reduce(.Add, (a0 +% a1) +% (a2 +% a3)) >= 65535) return 65535;
                    if (probe_groups <= (1 << 16)) probe_groups *= 2;
                }
            } else {
                probe_groups = len;
            }
        }
        a0 = (a0 +% a1) +% (a2 +% a3);
    }
    while (len - offset >= 16) : (offset += 16) {
        a0 +%= psadBw128(zero, loadV(U8x16, ptr + offset));
    }
    const rem = len - offset;
    if (rem != 0) {
        a0 +%= psadBw128(zero, loadV(U8x16, ptr + len - 16) & loadMask16(U8x16, rem));
    }
    return clampU64(Acc, @reduce(.Add, a0));
}

// ============================================================================
// u16 -> u16 / u32 / u64
// ============================================================================

inline fn sumU16(comptime Acc: type, src: []const u16) Acc {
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
