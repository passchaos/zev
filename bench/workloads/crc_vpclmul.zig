//! 256-bit VEX VPCLMULQDQ folding kernels for IEEE CRC-32 and Castagnoli CRC-32C.
//! Comptime-gated on targets enabling AVX2 + VPCLMULQDQ, with optional dual-port
//! VPCLMULQDQ (Port 5) + 3-way CRC32Q (Port 1) hybrid path for Castagnoli when
//! SSE4.2 is also present in the compiled target.
const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");
const poly = @import("crc_polynomial.zig");
const sse42 = @import("crc_sse42.zig");

const Fold128 = @Vector(2, u64);
const Fold256 = @Vector(4, u64);
const castagnoli_poly: u32 = 0x82f63b78;
const has_sse42 = builtin.cpu.arch == .x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2);

inline fn load128(ptr: [*]const u8) Fold128 {
    return @bitCast(ptr[0..16].*);
}

inline fn load256(ptr: [*]const u8) Fold256 {
    return @bitCast(ptr[0..32].*);
}

inline fn fold128(a: Fold128, b: Fold128, comptime immediate: u8) Fold128 {
    return z.intrinsics.x86.carrylessMul(a, b, immediate & 1, (immediate >> 4) & 1);
}

inline fn reduceFold128(a: Fold128, b: Fold128, keys: Fold128) Fold128 {
    return (fold128(a, keys, 0x00) ^ fold128(a, keys, 0x11)) ^ b;
}

inline fn fold256(a: Fold256, b: Fold256, comptime immediate: u8) Fold256 {
    return z.intrinsics.x86.carrylessMul256(a, b, immediate & 1, (immediate >> 4) & 1);
}

inline fn reduceFold256(a: Fold256, b: Fold256, keys: Fold256) Fold256 {
    return (fold256(a, keys, 0x00) ^ fold256(a, keys, 0x11)) ^ b;
}

inline fn shiftRight8(v: Fold128) Fold128 {
    return @shuffle(u64, v, Fold128{ 0, 0 }, @Vector(2, i32){ 1, -1 });
}

inline fn shiftRight4(v: Fold128) Fold128 {
    const words: @Vector(4, u32) = @bitCast(v);
    const shifted = @shuffle(u32, words, @Vector(4, u32){ 0, 0, 0, 0 }, @Vector(4, i32){ 1, 2, 3, -1 });
    return @bitCast(shifted);
}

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

inline fn reduceCast128ViaCrc32q(x: Fold128) u64 {
    const c = z.intrinsics.x86.crc32CWord64(0, x[0]);
    return z.intrinsics.x86.crc32CWord64(c, x[1]);
}

pub fn foldPolynomial(comptime polynomial_reflected: u32, previous: u32, bytes: []const u8) u32 {
    const c = comptime poly.keys(polynomial_reflected);
    const len = bytes.len;
    const ptr = bytes.ptr;
    std.debug.assert(len >= 128);

    const k1024 = Fold256{ c.k1024_lo, c.k1024_hi, c.k1024_lo, c.k1024_hi };
    const k512 = Fold256{ c.k1, c.k2, c.k1, c.k2 };
    const k256 = Fold256{ c.k256_lo, c.k256_hi, c.k256_lo, c.k256_hi };
    const k128 = Fold128{ c.k3, c.k4 };

    var y0 = load256(ptr) ^ Fold256{ ~previous, 0, 0, 0 };
    var y1 = load256(ptr + 32);
    var y2 = load256(ptr + 64);
    var y3 = load256(ptr + 96);
    var index: usize = 128;

    if (len >= 256) {
        var a4 = load256(ptr + 128);
        var a5 = load256(ptr + 160);
        var a6 = load256(ptr + 192);
        var a7 = load256(ptr + 224);
        index = 256;

        const k2048 = Fold256{ c.k2048_lo, c.k2048_hi, c.k2048_lo, c.k2048_hi };
        while (index + 256 <= len) : (index += 256) {
            y0 = reduceFold256(y0, load256(ptr + index), k2048);
            y1 = reduceFold256(y1, load256(ptr + index + 32), k2048);
            y2 = reduceFold256(y2, load256(ptr + index + 64), k2048);
            y3 = reduceFold256(y3, load256(ptr + index + 96), k2048);
            a4 = reduceFold256(a4, load256(ptr + index + 128), k2048);
            a5 = reduceFold256(a5, load256(ptr + index + 160), k2048);
            a6 = reduceFold256(a6, load256(ptr + index + 192), k2048);
            a7 = reduceFold256(a7, load256(ptr + index + 224), k2048);
        }
        y0 = reduceFold256(y0, a4, k1024);
        y1 = reduceFold256(y1, a5, k1024);
        y2 = reduceFold256(y2, a6, k1024);
        y3 = reduceFold256(y3, a7, k1024);
        if (index + 128 <= len) {
            y0 = reduceFold256(y0, load256(ptr + index), k1024);
            y1 = reduceFold256(y1, load256(ptr + index + 32), k1024);
            y2 = reduceFold256(y2, load256(ptr + index + 64), k1024);
            y3 = reduceFold256(y3, load256(ptr + index + 96), k1024);
            index += 128;
        }
    }

    y2 = reduceFold256(y0, y2, k512);
    y3 = reduceFold256(y1, y3, k512);
    var y = reduceFold256(y2, y3, k256);

    while (index + 32 <= len) : (index += 32) {
        y = reduceFold256(y, load256(ptr + index), k256);
    }

    const lo = Fold128{ y[0], y[1] };
    const hi = Fold128{ y[2], y[3] };
    var x = reduceFold128(lo, hi, k128);

    if (index + 16 <= len) {
        x = reduceFold128(x, load128(ptr + index), k128);
        index += 16;
    }

    if (comptime polynomial_reflected == castagnoli_poly and has_sse42) {
        const crc = reduceCast128ViaCrc32q(x);
        return sse42.finishShort(crc, ptr + index, len - index);
    }

    if (index < len) {
        const rem = len - index;
        const tail_keys = comptime poly.tailKeys(polynomial_reflected);
        const t_top = load128(ptr + len - 16) & poly.top_byte_masks[rem];
        x = reduceFold128(x, t_top, tail_keys[rem]);
    }
    return barrettReduce128(polynomial_reflected, x);
}

inline fn hybridCastBlock(comptime iters: usize, initial: u64, base: [*]const u8) u64 {
    // Each iteration interleaves 256B of 8-way 256-bit VPCLMULQDQ (Port 5)
    // with 3 * 32B = 96B of 3-way parallel CRC32Q (Port 1) -> 352B/iter.
    const v_bytes = iters * 256;
    const lane_bytes = iters * 32;
    const c_total = 3 * lane_bytes;

    const c = comptime poly.keys(castagnoli_poly);
    const k2048 = Fold256{ c.k2048_lo, c.k2048_hi, c.k2048_lo, c.k2048_hi };
    const k1024 = Fold256{ c.k1024_lo, c.k1024_hi, c.k1024_lo, c.k1024_hi };
    const k512 = Fold256{ c.k1, c.k2, c.k1, c.k2 };
    const k256 = Fold256{ c.k256_lo, c.k256_hi, c.k256_lo, c.k256_hi };
    const k128 = Fold128{ c.k3, c.k4 };

    const kv = comptime poly.castagnoliShiftPclmul(c_total);
    const kc0 = comptime poly.castagnoliShiftPclmul(2 * lane_bytes);
    const kc1 = comptime poly.castagnoliShiftPclmul(lane_bytes);

    var a0 = load256(base) ^ Fold256{ initial, 0, 0, 0 };
    var a1 = load256(base + 32);
    var a2 = load256(base + 64);
    var a3 = load256(base + 96);
    var a4 = load256(base + 128);
    var a5 = load256(base + 160);
    var a6 = load256(base + 192);
    var a7 = load256(base + 224);

    const q0 = base + v_bytes;
    const q1 = q0 + lane_bytes;
    const q2 = q1 + lane_bytes;
    var c0: u64 = 0;
    var c1: u64 = 0;
    var c2: u64 = 0;

    inline for (.{ 0, 8, 16, 24 }) |off| {
        c0 = z.intrinsics.x86.crc32CWord64(c0, std.mem.readInt(u64, (q0 + off)[0..8], .little));
        c1 = z.intrinsics.x86.crc32CWord64(c1, std.mem.readInt(u64, (q1 + off)[0..8], .little));
        c2 = z.intrinsics.x86.crc32CWord64(c2, std.mem.readInt(u64, (q2 + off)[0..8], .little));
    }

    var step: usize = 1;
    while (step < iters) : (step += 1) {
        const vp = base + step * 256;
        const qp = step * 32;
        a0 = reduceFold256(a0, load256(vp), k2048);
        a1 = reduceFold256(a1, load256(vp + 32), k2048);
        c0 = z.intrinsics.x86.crc32CWord64(c0, std.mem.readInt(u64, (q0 + qp)[0..8], .little));
        c1 = z.intrinsics.x86.crc32CWord64(c1, std.mem.readInt(u64, (q1 + qp)[0..8], .little));
        c2 = z.intrinsics.x86.crc32CWord64(c2, std.mem.readInt(u64, (q2 + qp)[0..8], .little));

        a2 = reduceFold256(a2, load256(vp + 64), k2048);
        a3 = reduceFold256(a3, load256(vp + 96), k2048);
        c0 = z.intrinsics.x86.crc32CWord64(c0, std.mem.readInt(u64, (q0 + qp + 8)[0..8], .little));
        c1 = z.intrinsics.x86.crc32CWord64(c1, std.mem.readInt(u64, (q1 + qp + 8)[0..8], .little));
        c2 = z.intrinsics.x86.crc32CWord64(c2, std.mem.readInt(u64, (q2 + qp + 8)[0..8], .little));

        a4 = reduceFold256(a4, load256(vp + 128), k2048);
        a5 = reduceFold256(a5, load256(vp + 160), k2048);
        c0 = z.intrinsics.x86.crc32CWord64(c0, std.mem.readInt(u64, (q0 + qp + 16)[0..8], .little));
        c1 = z.intrinsics.x86.crc32CWord64(c1, std.mem.readInt(u64, (q1 + qp + 16)[0..8], .little));
        c2 = z.intrinsics.x86.crc32CWord64(c2, std.mem.readInt(u64, (q2 + qp + 16)[0..8], .little));

        a6 = reduceFold256(a6, load256(vp + 192), k2048);
        a7 = reduceFold256(a7, load256(vp + 224), k2048);
        c0 = z.intrinsics.x86.crc32CWord64(c0, std.mem.readInt(u64, (q0 + qp + 24)[0..8], .little));
        c1 = z.intrinsics.x86.crc32CWord64(c1, std.mem.readInt(u64, (q1 + qp + 24)[0..8], .little));
        c2 = z.intrinsics.x86.crc32CWord64(c2, std.mem.readInt(u64, (q2 + qp + 24)[0..8], .little));
    }

    const y0 = reduceFold256(a0, a4, k1024);
    const y1 = reduceFold256(a1, a5, k1024);
    var y2 = reduceFold256(a2, a6, k1024);
    var y3 = reduceFold256(a3, a7, k1024);
    y2 = reduceFold256(y0, y2, k512);
    y3 = reduceFold256(y1, y3, k512);
    const y = reduceFold256(y2, y3, k256);
    const x = reduceFold128(.{ y[0], y[1] }, .{ y[2], y[3] }, k128);
    const vc = reduceCast128ViaCrc32q(x);

    const mv = fold128(.{ vc, 0 }, .{ kv, 0 }, 0x00);
    const m0 = fold128(.{ c0, 0 }, .{ kc0, 0 }, 0x00);
    const m1 = fold128(.{ c1, 0 }, .{ kc1, 0 }, 0x00);
    return z.intrinsics.x86.crc32CWord64(0, ((mv ^ m0) ^ m1)[0]) ^ c2;
}

noinline fn castagnoliHybridWide(previous: u32, bytes: []const u8) u32 {
    var crc: u64 = ~previous;
    var index: usize = 0;
    const len = bytes.len;
    const ptr = bytes.ptr;

    while (index + 32 * 352 <= len) : (index += 32 * 352) {
        crc = hybridCastBlock(32, crc, ptr + index);
    }
    while (index + 10 * 352 <= len) : (index += 10 * 352) {
        crc = hybridCastBlock(10, crc, ptr + index);
    }
    if (len - index >= 128) {
        return foldPolynomial(castagnoli_poly, ~@as(u32, @truncate(crc)), bytes[index..]);
    }
    return sse42.finishShort(crc, ptr + index, len - index);
}

pub fn foldCastagnoli(previous: u32, bytes: []const u8) u32 {
    if (comptime has_sse42) {
        if (bytes.len >= 10 * 352) {
            return castagnoliHybridWide(previous, bytes);
        }
    }
    return foldPolynomial(castagnoli_poly, previous, bytes);
}
