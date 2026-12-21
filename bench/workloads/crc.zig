//! Vort IEEE CRC-32 fold adapted to ordinary slices and Zev's PCLMUL primitive.
const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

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

const k1: u64 = 0x154442bd4;
const k2: u64 = 0x1c6e41596;
const k3: u64 = 0x1751997d0;
const k4: u64 = 0x0ccaa009e;
const k5: u64 = 0x163cd6124;
const poly: u64 = 0x1db710641;
const mu: u64 = 0x1f7011641;
const polynomial_reflected: u32 = 0xedb8_8320;
const Fold128 = @Vector(2, u64);

/// Minimum length the caller must guarantee before calling.
pub const min_input_len: usize = 128;

pub fn ieeePclmul(previous: u32, bytes: []const u8) u32 {
    const len = bytes.len;
    std.debug.assert(len >= min_input_len);
    var index: usize = 0;
    var x3: Fold128 = @bitCast(bytes[index..][0..16].*);
    index += 16;
    var x2: Fold128 = @bitCast(bytes[index..][0..16].*);
    index += 16;
    var x1: Fold128 = @bitCast(bytes[index..][0..16].*);
    index += 16;
    var x0: Fold128 = @bitCast(bytes[index..][0..16].*);
    index += 16;
    x3[0] ^= @as(u64, ~previous);

    const k1k2 = Fold128{ k1, k2 };
    while (index + 64 <= len) : (index += 64) {
        x3 = reduceFold(x3, @bitCast(bytes[index..][0..16].*), k1k2);
        x2 = reduceFold(x2, @bitCast(bytes[index + 16 ..][0..16].*), k1k2);
        x1 = reduceFold(x1, @bitCast(bytes[index + 32 ..][0..16].*), k1k2);
        x0 = reduceFold(x0, @bitCast(bytes[index + 48 ..][0..16].*), k1k2);
    }

    const k3k4 = Fold128{ k3, k4 };
    var x = reduceFold(x3, x2, k3k4);
    x = reduceFold(x, x1, k3k4);
    x = reduceFold(x, x0, k3k4);
    while (index + 16 <= len) : (index += 16) {
        x = reduceFold(x, @bitCast(bytes[index..][0..16].*), k3k4);
    }

    // The hot four-lane fold stays in XMM registers. Convert once for the
    // final scalar-shaped 128->64->32 Barrett reduction.
    var reduced: u128 = @bitCast(x);
    const k3k4_scalar = (@as(u128, k4) << 64) | k3;
    reduced = clmul(reduced, k3k4_scalar, 0x10) ^ (reduced >> 64);
    const k5_wide: u128 = k5;
    reduced = clmul(reduced & 0xffff_ffff, k5_wide, 0x00) ^ (reduced >> 32);

    const poly_mu = (@as(u128, mu) << 64) | poly;
    const t1 = clmul(reduced & 0xffff_ffff, poly_mu, 0x10);
    const t2 = clmul(t1 & 0xffff_ffff, poly_mu, 0x00);
    var crc: u32 = @truncate((reduced ^ t2) >> 32);

    // Fewer than sixteen tail bytes: a bitwise finish avoids carrying the
    // 256-entry table into this object for at most fifteen bytes.
    while (index < len) : (index += 1) {
        crc ^= bytes[index];
        for (0..8) |_| {
            const mask: u32 = 0 -% (crc & 1);
            crc = (crc >> 1) ^ (polynomial_reflected & mask);
        }
    }
    return ~crc;
}

inline fn reduceFold(a: Fold128, b: Fold128, keys: Fold128) Fold128 {
    return b ^ fold(a, keys, 0x00) ^ fold(a, keys, 0x11);
}

inline fn fold(a: Fold128, b: Fold128, comptime immediate: u8) Fold128 {
    return z.intrinsics.x86.carrylessMul(a, b, immediate & 1, (immediate >> 4) & 1);
}

inline fn clmul(a: u128, b: u128, comptime immediate: u8) u128 {
    return @bitCast(fold(@bitCast(a), @bitCast(b), immediate));
}

/// CRC-32C is an independent entry and polynomial, never the IEEE fallback.
pub fn castagnoliSse42(previous: u32, bytes: []const u8) u32 {
    if (comptime builtin.cpu.arch != .x86_64 or !std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2))
        @compileError("CRC-32C SSE4.2 entry requires an x86_64+sse4_2 object");
    var crc: u64 = ~previous;
    var index: usize = 0;
    while (bytes.len - index >= 8) : (index += 8) {
        const value = std.mem.readInt(u64, bytes[index..][0..8], .little);
        asm ("crc32q %[value], %[acc]"
            : [acc] "+r" (crc),
            : [value] "r" (value),
        );
    }
    var acc: u32 = @truncate(crc);
    while (index < bytes.len) : (index += 1) {
        acc ^= bytes[index];
        for (0..8) |_| acc = (acc >> 1) ^ (0x82f63b78 & (0 -% (acc & 1)));
    }
    return ~acc;
}
