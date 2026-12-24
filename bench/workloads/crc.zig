//! Vort IEEE CRC-32 and Castagnoli CRC-32C kernels adapted to ordinary slices
//! and Zev's strictly ISA-isolated carryless-multiply / CRC32 primitives.
const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");
const poly = @import("crc_polynomial.zig");

pub fn ieee(previous: u32, bytes: []const u8) u32 {
    var state = std.hash.crc.Crc32IsoHdlc{ .crc = ~previous };
    state.update(bytes);
    return state.final();
}

pub fn castagnoli(previous: u32, bytes: []const u8) u32 {
    var state = std.hash.crc.Crc32Iscsi{ .crc = ~previous };
    state.update(bytes);
    return state.final();
}

const Fold128 = @Vector(2, u64);
const has_vpclmul256 = builtin.cpu.arch == .x86_64 and
    builtin.zig_backend == .stage2_llvm and
    std.Target.x86.featureSetHas(builtin.cpu.features, .avx2) and
    std.Target.x86.featureSetHas(builtin.cpu.features, .vpclmulqdq);

/// Minimum length the caller must guarantee before calling PCLMUL/PMULL entries.
pub const min_input_len: usize = 128;

pub fn ieeePclmul(previous: u32, bytes: []const u8) u32 {
    if (comptime builtin.cpu.arch != .x86_64 or !std.Target.x86.featureSetHas(builtin.cpu.features, .pclmul))
        @compileError("IEEE PCLMUL entry requires an x86_64+pclmul object");
    if (comptime has_vpclmul256) {
        return @import("crc_vpclmul.zig").foldPolynomial(0xedb88320, previous, bytes);
    }
    return foldPolynomial128(0xedb88320, previous, bytes);
}

pub fn ieeePmull(previous: u32, bytes: []const u8) u32 {
    if (comptime builtin.cpu.arch != .aarch64 or !std.Target.aarch64.featureSetHas(builtin.cpu.features, .aes))
        @compileError("IEEE PMULL entry requires an aarch64+aes object");
    return foldPolynomial128(0xedb88320, previous, bytes);
}

pub fn castagnoliPclmul(previous: u32, bytes: []const u8) u32 {
    if (comptime builtin.cpu.arch != .x86_64 or !std.Target.x86.featureSetHas(builtin.cpu.features, .pclmul))
        @compileError("Castagnoli PCLMUL entry requires an x86_64+pclmul object");
    if (comptime has_vpclmul256) {
        return @import("crc_vpclmul.zig").foldCastagnoli(previous, bytes);
    }
    return foldPolynomial128(0x82f63b78, previous, bytes);
}

pub fn castagnoliPmull(previous: u32, bytes: []const u8) u32 {
    if (comptime builtin.cpu.arch != .aarch64 or !std.Target.aarch64.featureSetHas(builtin.cpu.features, .aes))
        @compileError("Castagnoli PMULL entry requires an aarch64+aes object");
    return foldPolynomial128(0x82f63b78, previous, bytes);
}

inline fn load128(ptr: [*]const u8) Fold128 {
    return @bitCast(ptr[0..16].*);
}

inline fn fold128(a: Fold128, b: Fold128, comptime immediate: u8) Fold128 {
    return if (comptime builtin.cpu.arch == .aarch64)
        z.intrinsics.aarch64.carrylessMul(a, b, immediate & 1, (immediate >> 4) & 1)
    else
        z.intrinsics.x86.carrylessMul(a, b, immediate & 1, (immediate >> 4) & 1);
}

inline fn reduceFold128(a: Fold128, b: Fold128, keys: Fold128) Fold128 {
    return (fold128(a, keys, 0x00) ^ fold128(a, keys, 0x11)) ^ b;
}

inline fn shiftRight8(v: Fold128) Fold128 {
    return @shuffle(u64, v, Fold128{ 0, 0 }, @Vector(2, i32){ 1, -1 });
}

inline fn shiftRight4(v: Fold128) Fold128 {
    const words: @Vector(4, u32) = @bitCast(v);
    const shifted = @shuffle(u32, words, @Vector(4, u32){ 0, 0, 0, 0 }, @Vector(4, i32){ 1, 2, 3, -1 });
    return @bitCast(shifted);
}

/// Pure-vector 128 -> 64 -> 32 Barrett reduction (zero intermediate XMM<->GPR hops).
inline fn barrettReduce128(comptime polynomial_reflected: u32, x_in: Fold128) u32 {
    const c = comptime poly.keys(polynomial_reflected);
    const k3k4 = Fold128{ c.k3, c.k4 };
    const mask32 = Fold128{ 0xffff_ffff, 0 };

    var x = fold128(x_in, k3k4, 0x10) ^ shiftRight8(x_in);
    const k5v = Fold128{ c.k5, 0 };
    x = fold128(x & mask32, k5v, 0x00) ^ shiftRight4(x);

    const poly_mu = Fold128{ c.poly, c.mu };
    const t1 = fold128(x & mask32, poly_mu, 0x10);
    const t2 = fold128(t1 & mask32, poly_mu, 0x00);
    const words: @Vector(4, u32) = @bitCast(x ^ t2);
    return ~words[1];
}

/// Fold 1..15 remaining bytes using a masked overlapping 16-byte load and one
/// carryless-multiply fold. Caller guarantees `len >= 16` and `1 <= rem <= 15`.
inline fn foldTail128(comptime polynomial_reflected: u32, x: Fold128, last16_ptr: [*]const u8, rem: usize) Fold128 {
    const tail_keys = comptime poly.tailKeys(polynomial_reflected);
    const t_top = load128(last16_ptr) & poly.top_byte_masks[rem];
    return reduceFold128(x, t_top, tail_keys[rem]);
}

fn foldPolynomial128(comptime polynomial_reflected: u32, previous: u32, bytes: []const u8) u32 {
    const c = comptime poly.keys(polynomial_reflected);
    const len = bytes.len;
    const ptr = bytes.ptr;
    std.debug.assert(len >= min_input_len);

    const k512 = Fold128{ c.k1, c.k2 };
    const k256 = Fold128{ c.k256_lo, c.k256_hi };
    const k128 = Fold128{ c.k3, c.k4 };

    var v0 = load128(ptr) ^ Fold128{ ~previous, 0 };
    var v1 = load128(ptr + 16);
    var v2 = load128(ptr + 32);
    var v3 = load128(ptr + 48);
    var index: usize = 64;

    if (len >= 256) {
        var x4 = load128(ptr + 64);
        var x5 = load128(ptr + 80);
        var x6 = load128(ptr + 96);
        var x7 = load128(ptr + 112);
        index = 128;

        const k1024 = Fold128{ c.k1024_lo, c.k1024_hi };
        while (index + 128 <= len) : (index += 128) {
            v0 = reduceFold128(v0, load128(ptr + index), k1024);
            v1 = reduceFold128(v1, load128(ptr + index + 16), k1024);
            v2 = reduceFold128(v2, load128(ptr + index + 32), k1024);
            v3 = reduceFold128(v3, load128(ptr + index + 48), k1024);
            x4 = reduceFold128(x4, load128(ptr + index + 64), k1024);
            x5 = reduceFold128(x5, load128(ptr + index + 80), k1024);
            x6 = reduceFold128(x6, load128(ptr + index + 96), k1024);
            x7 = reduceFold128(x7, load128(ptr + index + 112), k1024);
        }
        v0 = reduceFold128(v0, x4, k512);
        v1 = reduceFold128(v1, x5, k512);
        v2 = reduceFold128(v2, x6, k512);
        v3 = reduceFold128(v3, x7, k512);
        if (index + 64 <= len) {
            v0 = reduceFold128(v0, load128(ptr + index), k512);
            v1 = reduceFold128(v1, load128(ptr + index + 16), k512);
            v2 = reduceFold128(v2, load128(ptr + index + 32), k512);
            v3 = reduceFold128(v3, load128(ptr + index + 48), k512);
            index += 64;
        }
    } else {
        while (index + 64 <= len) : (index += 64) {
            v0 = reduceFold128(v0, load128(ptr + index), k512);
            v1 = reduceFold128(v1, load128(ptr + index + 16), k512);
            v2 = reduceFold128(v2, load128(ptr + index + 32), k512);
            v3 = reduceFold128(v3, load128(ptr + index + 48), k512);
        }
    }

    // Parallel tree reduction: 4 -> 2 -> 1
    v2 = reduceFold128(v0, v2, k256);
    v3 = reduceFold128(v1, v3, k256);
    var x = reduceFold128(v2, v3, k128);

    while (index + 16 <= len) : (index += 16) {
        x = reduceFold128(x, load128(ptr + index), k128);
    }

    if (comptime polynomial_reflected == 0x82f63b78 and
        builtin.cpu.arch == .x86_64 and
        std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2))
    {
        const c0 = z.intrinsics.x86.crc32CWord64(0, x[0]);
        const crc = z.intrinsics.x86.crc32CWord64(c0, x[1]);
        return @import("crc_sse42.zig").finishShort(crc, ptr + index, len - index);
    }

    if (index < len) {
        x = foldTail128(polynomial_reflected, x, ptr + len - 16, len - index);
    }
    return barrettReduce128(polynomial_reflected, x);
}

/// CRC-32C is an independent entry and polynomial, never the IEEE fallback.
pub fn castagnoliSse42(previous: u32, bytes: []const u8) u32 {
    if (comptime builtin.cpu.arch != .x86_64 or !std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2))
        @compileError("CRC-32C SSE4.2 entry requires an x86_64+sse4_2 object");
    return @import("crc_sse42.zig").update(previous, bytes);
}

pub fn castagnoliArm(previous: u32, bytes: []const u8) u32 {
    var accumulator: u32 = ~previous;
    var offset: usize = 0;
    while (bytes.len - offset >= 8) : (offset += 8) {
        const word = std.mem.readInt(u64, bytes[offset..][0..8], .little);
        accumulator = z.intrinsics.aarch64.crc32CWord(accumulator, word);
    }
    for (bytes[offset..]) |byte| {
        accumulator = z.intrinsics.aarch64.crc32CByte(accumulator, byte);
    }
    return ~accumulator;
}
