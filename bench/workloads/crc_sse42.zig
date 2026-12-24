//! Parallel SSE4.2 CRC-32C (Castagnoli) kernel with strict ISA isolation.
//! Runs 3-way independent CRC32Q streams to saturate hardware execution throughput,
//! combining streams via comptime-gated PCLMULQDQ when available or balanced-tree
//! pure-SSE4.2 GF(2) combine tables with zero PCLMUL instructions otherwise.
const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");
const poly = @import("crc_polynomial.zig");

const castagnoli_poly: u32 = 0x82f63b78;
const has_pclmul = builtin.cpu.arch == .x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .pclmul);

const NibbleTable = [8][16]u32;
const ByteTable = [4][256]u32;

inline fn applyNibbleTree(comptime t: NibbleTable, v: u32) u32 {
    const a = (t[0][v & 0xf] ^ t[1][(v >> 4) & 0xf]) ^ (t[2][(v >> 8) & 0xf] ^ t[3][(v >> 12) & 0xf]);
    const b = (t[4][(v >> 16) & 0xf] ^ t[5][(v >> 20) & 0xf]) ^ (t[6][(v >> 24) & 0xf] ^ t[7][v >> 28]);
    return a ^ b;
}

inline fn applyByteTree(comptime t: ByteTable, v: u32) u32 {
    return (t[0][v & 0xff] ^ t[1][(v >> 8) & 0xff]) ^ (t[2][(v >> 16) & 0xff] ^ t[3][v >> 24]);
}

inline fn combine3(comptime chunk_bytes: usize, comptime use_nibble: bool, c0: u32, c1: u32, c2: u32) u64 {
    if (comptime has_pclmul) {
        const k2 = comptime poly.castagnoliShiftPclmul(2 * chunk_bytes);
        const k1 = comptime poly.castagnoliShiftPclmul(chunk_bytes);
        const v0 = z.intrinsics.x86.carrylessMul(.{ c0, 0 }, .{ k2, 0 }, 0, 0);
        const v1 = z.intrinsics.x86.carrylessMul(.{ c1, 0 }, .{ k1, 0 }, 0, 0);
        const merged: u64 = (v0 ^ v1)[0];
        return z.intrinsics.x86.crc32CWord64(0, merged) ^ c2;
    } else if (comptime use_nibble) {
        const t2 = comptime poly.shiftNibbleTable(castagnoli_poly, 2 * chunk_bytes);
        const t1 = comptime poly.shiftNibbleTable(castagnoli_poly, chunk_bytes);
        return @as(u64, (applyNibbleTree(t2, c0) ^ applyNibbleTree(t1, c1)) ^ c2);
    } else {
        const t2 = comptime poly.shiftByteTable(castagnoli_poly, 2 * chunk_bytes);
        const t1 = comptime poly.shiftByteTable(castagnoli_poly, chunk_bytes);
        return @as(u64, (applyByteTree(t2, c0) ^ applyByteTree(t1, c1)) ^ c2);
    }
}

inline fn block3Way(comptime chunk_bytes: usize, comptime use_nibble: bool, initial: u64, ptr: [*]const u8) u64 {
    var c0: u64 = initial;
    var c1: u64 = 0;
    var c2: u64 = 0;
    const p0 = ptr;
    const p1 = ptr + chunk_bytes;
    const p2 = ptr + 2 * chunk_bytes;
    var i: usize = 0;
    while (i < chunk_bytes) : (i += 32) {
        inline for (.{ 0, 8, 16, 24 }) |off| {
            c0 = z.intrinsics.x86.crc32CWord64(c0, std.mem.readInt(u64, (p0 + i + off)[0..8], .little));
            c1 = z.intrinsics.x86.crc32CWord64(c1, std.mem.readInt(u64, (p1 + i + off)[0..8], .little));
            c2 = z.intrinsics.x86.crc32CWord64(c2, std.mem.readInt(u64, (p2 + i + off)[0..8], .little));
        }
    }
    return combine3(chunk_bytes, use_nibble, @truncate(c0), @truncate(c1), @truncate(c2));
}

pub inline fn finishShort(initial: u64, ptr_in: [*]const u8, len_in: usize) u32 {
    var acc: u64 = initial;
    var p = ptr_in;
    var rem = len_in;
    while (rem >= 8) : ({
        p += 8;
        rem -= 8;
    }) {
        acc = z.intrinsics.x86.crc32CWord64(acc, std.mem.readInt(u64, p[0..8], .little));
    }
    var crc: u32 = @truncate(acc);
    if (rem != 0) {
        if (rem >= 4) {
            crc = z.intrinsics.x86.crc32CDword(crc, std.mem.readInt(u32, p[0..4], .little));
            p += 4;
            rem -= 4;
        }
        if (rem >= 2) {
            crc = z.intrinsics.x86.crc32CShort(crc, std.mem.readInt(u16, p[0..2], .little));
            p += 2;
            rem -= 2;
        }
        if (rem != 0) {
            crc = z.intrinsics.x86.crc32CByte(crc, p[0]);
        }
    }
    return ~crc;
}

noinline fn updateWide(initial: u64, ptr_in: [*]const u8, len_in: usize) u32 {
    var acc: u64 = initial;
    var p = ptr_in;
    var rem = len_in;

    // 3 * 3072 = 9216B: distinct offsets mod 4096, nibble combine has <0.5% overhead and tiny .rodata.
    while (rem >= 3 * 3072) : ({
        p += 3 * 3072;
        rem -= 3 * 3072;
    }) {
        acc = block3Way(3072, true, acc, p);
    }
    while (rem >= 3 * 1024) : ({
        p += 3 * 1024;
        rem -= 3 * 1024;
    }) {
        acc = block3Way(1024, false, acc, p);
    }
    while (rem >= 3 * 256) : ({
        p += 3 * 256;
        rem -= 3 * 256;
    }) {
        acc = block3Way(256, false, acc, p);
    }
    while (rem >= 3 * 64) : ({
        p += 3 * 64;
        rem -= 3 * 64;
    }) {
        acc = block3Way(64, false, acc, p);
    }
    if (rem >= 3 * 32) {
        acc = block3Way(32, false, acc, p);
        p += 3 * 32;
        rem -= 3 * 32;
    }

    return finishShort(acc, p, rem);
}

pub fn update(previous: u32, bytes: []const u8) u32 {
    const initial: u64 = ~previous;
    if (bytes.len >= 3 * 32) {
        return updateWide(initial, bytes.ptr, bytes.len);
    }
    return finishShort(initial, bytes.ptr, bytes.len);
}
