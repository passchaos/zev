const std = @import("std");
const builtin = @import("builtin");
const blocks = @import("../block.zig");

const llvm_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const has_sse2 = llvm_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
const has_avx2 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

pub const supported = has_sse2;
pub const has_long_avx2 = has_avx2;
pub const short_min: usize = if (has_avx2) 32 else 16;

const U8x16 = @Vector(16, u8);
const U8x32 = @Vector(32, u8);
const I8x16 = @Vector(16, i8);
const I8x32 = @Vector(32, i8);
const U16x16 = @Vector(16, u16);
const I16x16 = @Vector(16, i16);
const I32x8 = @Vector(8, i32);
const U64x2 = @Vector(2, u64);
const U64x4 = @Vector(4, u64);

// Direct @extern calls avoid assigning intrinsic addresses to Debug locals.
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

inline fn pmaddWd256(a: I16x16, b: I16x16) I32x8 {
    return @extern(*const fn (I16x16, I16x16) callconv(.c) I32x8, .{
        .name = "llvm.x86.avx2.pmadd.wd",
    })(a, b);
}

/// Computes the exact 64-bit modular sum of `src` (with zero-extension for u8
/// and sign-extension for i8). Truncating modulo 2^16 or 2^32 is exact because
/// 2^16 and 2^32 divide 2^64, allowing all 16/32/64-bit accumulators to share
/// one compiled kernel per input element type.
pub fn sumU64Long(comptime T: type, src: []const T) u64 {
    comptime {
        if (!has_avx2) @compileError("sumU64Long requires AVX2");
        if (T != u8 and T != i8) @compileError("byte wrapping sum requires u8 or i8 input");
    }
    return sumAvx2PmaddUb(T, src);
}

pub fn sumU64Short(comptime T: type, src: []const T) u64 {
    comptime {
        if (!supported) @compileError("unsupported byte wrapping sum target");
        if (T != u8 and T != i8) @compileError("byte wrapping sum requires u8 or i8 input");
    }
    if (comptime has_avx2) return sumAvx2Psad(T, src);
    return sumSse2Psad(T, src);
}

// High-throughput AVX2 path using VPMADDUBSW (2/cycle on P0/P1 vs 1/cycle P5
// for VPSADBW). Inner blocks bound u16/i16 sums strictly below overflow, then
// widen via VPMADDWD -> i32x8 (bounded below signed 32-bit overflow across all
// 8 lanes) -> 64-bit modular total.
fn sumAvx2PmaddUb(comptime T: type, src: []const T) u64 {
    const D32 = blocks.Block(T, .{ .fixed = 32 });
    const D16 = blocks.Block(T, .{ .fixed = 16 });
    const ones_i16: I16x16 = @splat(1);
    var offset: usize = 0;

    if (comptime T == u8) {
        const ones_i8: I8x32 = @splat(1);
        const bias_u16: U16x16 = @splat(0x8000);
        var total_u64: u64 = 0;
        // Inner block: <= 128 iters of 4*32B => lane max 128*510 = 65280 <= 65535.
        // Bias XOR shifts each u16 lane into [-32768, +32512]; VPMADDWD yields
        // [-65536, +65024]; 4 accumulators yield [-262144, +260096] per lane.
        // Outer loop: <= 512 flushes => 8-lane sum magnitude <= 1,073,741,824 < 2^31.
        while (src.len - offset >= 128) {
            var outer32: I32x8 = @splat(0);
            var flushes: u64 = 0;
            var blocks_left: usize = 512;
            while (blocks_left > 0 and src.len - offset >= 128) : (blocks_left -= 1) {
                var acc: [4]U16x16 = @splat(@splat(0));
                const iters = @min((src.len - offset) / 128, 128);
                for (0..iters) |_| {
                    inline for (0..4) |i| {
                        const v = D32.load(src[offset + i * 32 ..]);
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
            // Each flush subtracted 4 * 16 * 32768 = 1 << 21 across 64 u16 lanes.
            total_u64 +%= @as(u64, @bitCast(signed_part)) +% (flushes << 21);
        }
        const zero32: U8x32 = @splat(0);
        if (src.len - offset >= 32) {
            var tail32: U64x4 = @splat(0);
            while (src.len - offset >= 32) : (offset += 32)
                tail32 +%= psadBw256(zero32, D32.load(src[offset..]));
            total_u64 +%= @reduce(.Add, tail32);
        }
        if (src.len - offset >= 16) {
            const zero16: U8x16 = @splat(0);
            total_u64 +%= @reduce(.Add, psadBw128(zero16, D16.load(src[offset..])));
            offset += 16;
        }
        for (src[offset..]) |value| total_u64 +%= value;
        return total_u64;
    } else {
        const ones_u8: U8x32 = @splat(1);
        // Inner block: <= 127 iters of 4*32B => lane range [-32512, +32258] fits i16.
        // VPMADDWD yields [-65024, +64516]; 4 accumulators yield [-260096, +258064].
        // Outer loop: <= 512 flushes => 8-lane sum magnitude <= 1,065,353,216 < 2^31.
        var total_i64: i64 = 0;
        while (src.len - offset >= 128) {
            var outer32: I32x8 = @splat(0);
            var blocks_left: usize = 512;
            while (blocks_left > 0 and src.len - offset >= 128) : (blocks_left -= 1) {
                var acc: [4]I16x16 = @splat(@splat(0));
                const iters = @min((src.len - offset) / 128, 127);
                for (0..iters) |_| {
                    inline for (0..4) |i| {
                        const v = D32.load(src[offset + i * 32 ..]);
                        acc[i] +%= pmaddUbSw256(ones_u8, v);
                    }
                    offset += 128;
                }
                const s0 = pmaddWd256(acc[0], ones_i16);
                const s1 = pmaddWd256(acc[1], ones_i16);
                const s2 = pmaddWd256(acc[2], ones_i16);
                const s3 = pmaddWd256(acc[3], ones_i16);
                outer32 +%= (s0 +% s1) +% (s2 +% s3);
            }
            total_i64 +%= @as(i64, @reduce(.Add, outer32));
        }
        if (src.len - offset >= 32) {
            var tail16: I16x16 = @splat(0);
            while (src.len - offset >= 32) : (offset += 32)
                tail16 +%= pmaddUbSw256(ones_u8, D32.load(src[offset..]));
            total_i64 +%= @as(i64, @reduce(.Add, pmaddWd256(tail16, ones_i16)));
        }
        if (src.len - offset >= 16) {
            const zero16: U8x16 = @splat(0);
            const bias16: U8x16 = @splat(0x80);
            const raw: U8x16 = @bitCast(D16.load(src[offset..]));
            const biased_sum = @reduce(.Add, psadBw128(zero16, raw ^ bias16));
            total_i64 +%= @as(i64, @bitCast(biased_sum -% (16 << 7)));
            offset += 16;
        }
        for (src[offset..]) |value| total_i64 +%= value;
        return @bitCast(total_i64);
    }
}

// Low-latency AVX2 short-slice path (< 512 bytes) using VPSADBW directly.
fn sumAvx2Psad(comptime T: type, src: []const T) u64 {
    const D32 = blocks.Block(T, .{ .fixed = 32 });
    const zero32: U8x32 = @splat(0);
    const bias32: U8x32 = @splat(0x80);
    var acc: [4]U64x4 = @splat(@splat(0));
    var offset: usize = 0;

    while (src.len - offset >= 128) : (offset += 128) {
        inline for (0..4) |i| {
            const raw: U8x32 = @bitCast(D32.load(src[offset + i * 32 ..]));
            acc[i] +%= psadBw256(zero32, if (T == i8) raw ^ bias32 else raw);
        }
    }
    var combined = (acc[0] +% acc[1]) +% (acc[2] +% acc[3]);
    while (src.len - offset >= 32) : (offset += 32) {
        const raw: U8x32 = @bitCast(D32.load(src[offset..]));
        combined +%= psadBw256(zero32, if (T == i8) raw ^ bias32 else raw);
    }
    var total_u64: u64 = @reduce(.Add, combined);
    if (comptime T == i8) {
        total_u64 -%= @as(u64, offset) << 7;
        var res_i64: i64 = @bitCast(total_u64);
        for (src[offset..]) |value| res_i64 +%= value;
        return @bitCast(res_i64);
    }
    for (src[offset..]) |value| total_u64 +%= value;
    return total_u64;
}

// Baseline SSE2 and x86_64_v2 path using pure SSE2 PSADBW (16 bytes/instr).
fn sumSse2Psad(comptime T: type, src: []const T) u64 {
    const D16 = blocks.Block(T, .{ .fixed = 16 });
    const zero16: U8x16 = @splat(0);
    const bias16: U8x16 = @splat(0x80);
    var acc: [4]U64x2 = @splat(@splat(0));
    var offset: usize = 0;

    while (src.len - offset >= 64) : (offset += 64) {
        inline for (0..4) |i| {
            const raw: U8x16 = @bitCast(D16.load(src[offset + i * 16 ..]));
            acc[i] +%= psadBw128(zero16, if (T == i8) raw ^ bias16 else raw);
        }
    }
    var combined = (acc[0] +% acc[1]) +% (acc[2] +% acc[3]);
    while (src.len - offset >= 16) : (offset += 16) {
        const raw: U8x16 = @bitCast(D16.load(src[offset..]));
        combined +%= psadBw128(zero16, if (T == i8) raw ^ bias16 else raw);
    }
    var total_u64: u64 = @reduce(.Add, combined);
    if (comptime T == i8) {
        total_u64 -%= @as(u64, offset) << 7;
        var res_i64: i64 = @bitCast(total_u64);
        for (src[offset..]) |value| res_i64 +%= value;
        return @bitCast(res_i64);
    }
    for (src[offset..]) |value| total_u64 +%= value;
    return total_u64;
}
