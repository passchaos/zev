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

const Fold128 = @Vector(2, u64);

/// Minimum length the caller must guarantee before calling.
pub const min_input_len: usize = 128;

pub fn ieeePclmul(previous: u32, bytes: []const u8) u32 {
    if (comptime builtin.cpu.arch != .x86_64 or !std.Target.x86.featureSetHas(builtin.cpu.features, .pclmul))
        @compileError("IEEE PCLMUL entry requires an x86_64+pclmul object");
    return foldPolynomial(0xedb88320, previous, bytes);
}

pub fn ieeePmull(previous: u32, bytes: []const u8) u32 {
    if (comptime builtin.cpu.arch != .aarch64 or !std.Target.aarch64.featureSetHas(builtin.cpu.features, .aes))
        @compileError("IEEE PMULL entry requires an aarch64+aes object");
    return foldPolynomial(0xedb88320, previous, bytes);
}

pub fn castagnoliPclmul(previous: u32, bytes: []const u8) u32 {
    if (comptime builtin.cpu.arch != .x86_64 or !std.Target.x86.featureSetHas(builtin.cpu.features, .pclmul))
        @compileError("Castagnoli PCLMUL entry requires an x86_64+pclmul object");
    return foldPolynomial(0x82f63b78, previous, bytes);
}

pub fn castagnoliPmull(previous: u32, bytes: []const u8) u32 {
    if (comptime builtin.cpu.arch != .aarch64 or !std.Target.aarch64.featureSetHas(builtin.cpu.features, .aes))
        @compileError("Castagnoli PMULL entry requires an aarch64+aes object");
    return foldPolynomial(0x82f63b78, previous, bytes);
}

fn foldPolynomial(comptime polynomial_reflected: u32, previous: u32, bytes: []const u8) u32 {
    const constants = comptime @import("crc_polynomial.zig").keys(polynomial_reflected);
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

    const k1k2 = Fold128{ constants.k1, constants.k2 };
    while (index + 64 <= len) : (index += 64) {
        x3 = reduceFold(x3, @bitCast(bytes[index..][0..16].*), k1k2);
        x2 = reduceFold(x2, @bitCast(bytes[index + 16 ..][0..16].*), k1k2);
        x1 = reduceFold(x1, @bitCast(bytes[index + 32 ..][0..16].*), k1k2);
        x0 = reduceFold(x0, @bitCast(bytes[index + 48 ..][0..16].*), k1k2);
    }

    const k3k4 = Fold128{ constants.k3, constants.k4 };
    var x = reduceFold(x3, x2, k3k4);
    x = reduceFold(x, x1, k3k4);
    x = reduceFold(x, x0, k3k4);
    while (index + 16 <= len) : (index += 16) {
        x = reduceFold(x, @bitCast(bytes[index..][0..16].*), k3k4);
    }

    // The hot four-lane fold stays in XMM registers. Convert once for the
    // final scalar-shaped 128->64->32 Barrett reduction.
    var reduced: u128 = @bitCast(x);
    const k3k4_scalar = (@as(u128, constants.k4) << 64) | constants.k3;
    reduced = clmul(reduced, k3k4_scalar, 0x10) ^ (reduced >> 64);
    const k5_wide: u128 = constants.k5;
    reduced = clmul(reduced & 0xffff_ffff, k5_wide, 0x00) ^ (reduced >> 32);

    const poly_mu = (@as(u128, constants.mu) << 64) | constants.poly;
    const t1 = clmul(reduced & 0xffff_ffff, poly_mu, 0x10);
    const t2 = clmul(t1 & 0xffff_ffff, poly_mu, 0x00);
    var crc: u32 = @truncate((reduced ^ t2) >> 32);

    // Fewer than sixteen bytes: use admitted raw CRC instructions where the
    // object target permits them; otherwise avoid carrying a 256-entry table.
    while (index < len) : (index += 1) {
        crc = finishByte(polynomial_reflected, crc, bytes[index]);
    }
    return ~crc;
}

inline fn reduceFold(a: Fold128, b: Fold128, keys: Fold128) Fold128 {
    return b ^ fold(a, keys, 0x00) ^ fold(a, keys, 0x11);
}

inline fn fold(a: Fold128, b: Fold128, comptime immediate: u8) Fold128 {
    return if (comptime builtin.cpu.arch == .aarch64)
        z.intrinsics.aarch64.carrylessMul(a, b, immediate & 1, (immediate >> 4) & 1)
    else
        z.intrinsics.x86.carrylessMul(a, b, immediate & 1, (immediate >> 4) & 1);
}

inline fn clmul(a: u128, b: u128, comptime immediate: u8) u128 {
    return @bitCast(fold(@bitCast(a), @bitCast(b), immediate));
}

/// CRC-32C is an independent entry and polynomial, never the IEEE fallback.
pub fn castagnoliSse42(previous: u32, bytes: []const u8) u32 {
    if (comptime builtin.cpu.arch != .x86_64 or !std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2))
        @compileError("CRC-32C SSE4.2 entry requires an x86_64+sse4_2 object");
    var crc: u32 = ~previous;
    var index: usize = 0;
    while (bytes.len - index >= 8) : (index += 8) {
        const value = std.mem.readInt(u64, bytes[index..][0..8], .little);
        crc = z.intrinsics.x86.crc32CWord(crc, value);
    }
    while (index < bytes.len) : (index += 1) {
        crc = z.intrinsics.x86.crc32CByte(crc, bytes[index]);
    }
    return ~crc;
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

inline fn finishByte(comptime polynomial: u32, accumulator: u32, byte: u8) u32 {
    if (comptime builtin.cpu.arch == .aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .crc)) {
        return if (comptime polynomial == 0xedb88320) z.intrinsics.aarch64.crc32Byte(accumulator, byte) else z.intrinsics.aarch64.crc32CByte(accumulator, byte);
    }
    if (comptime polynomial == 0x82f63b78 and builtin.cpu.arch == .x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2))
        return z.intrinsics.x86.crc32CByte(accumulator, byte);
    var result = accumulator ^ byte;
    for (0..8) |_| result = (result >> 1) ^ (polynomial & (0 -% (result & 1)));
    return result;
}
