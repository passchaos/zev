const std = @import("std");
const builtin = @import("builtin");
const blocks = @import("../block.zig");
const tail_x86 = if (builtin.cpu.arch == .aarch64) @import("../ops/tail_aarch64.zig") else @import("../ops/tail_x86.zig");

const has_neon = builtin.cpu.arch == .aarch64 and builtin.cpu.arch.endian() == .little and
    builtin.zig_backend == .stage2_llvm and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
const is_x86 = (builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and std.Target.x86.featureSetHas(builtin.cpu.features, .sse2)) or has_neon;
const has_ssse3 = builtin.cpu.arch == .x86_64 and is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3);
const has_avx2 = builtin.cpu.arch == .x86_64 and is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

const U8x16 = @Vector(16, u8);
const I8x16 = @Vector(16, i8);
const I16x8 = @Vector(8, i16);
const I32x4 = @Vector(4, i32);
const U64x2 = @Vector(2, u64);

const U8x32 = @Vector(32, u8);
const I8x32 = @Vector(32, i8);
const U16x16 = @Vector(16, u16);
const I16x16 = @Vector(16, i16);
const I32x8 = @Vector(8, i32);
const U64x4 = @Vector(4, u64);

pub fn supported(comptime T: type, comptime Acc: type) bool {
    if (!is_x86) return false;
    return switch (T) {
        u8 => switch (Acc) {
            u16, i16, u32, i32, u64, i64 => true,
            else => false,
        },
        i8 => switch (Acc) {
            i16, i32, i64 => true,
            else => false,
        },
        else => false,
    };
}

pub inline fn sum(comptime T: type, comptime Acc: type, src: []const T) Acc {
    comptime std.debug.assert(supported(T, Acc));
    const UnsignedAcc = @Int(.unsigned, @bitSizeOf(Acc));
    return @bitCast(@as(UnsignedAcc, @truncate(sumU64(T, src))));
}

pub fn sumU64(comptime T: type, src: []const T) align(64) u64 {
    comptime std.debug.assert(is_x86 and (T == u8 or T == i8));
    if (comptime has_avx2) {
        const pmadd_threshold = if (T == u8) 2048 else 512;
        if (src.len >= pmadd_threshold) {
            return @call(.never_inline, sumAvx2PmaddUb, .{ T, src });
        }
        return sumAvx2Psad(T, src);
    }
    if (comptime has_neon) {
        return sumNeonBytes(T, src);
    }
    if (comptime has_ssse3 and T == i8) {
        if (src.len >= 512) {
            return @call(.never_inline, sumSsse3PmaddUbI8, .{src});
        }
    }
    return sumSse2Psad(T, src);
}

inline fn psadBw128(a: U8x16, b: U8x16) U64x2 {
    if (comptime has_neon) {
        return .{ @import("../intrinsics/aarch64.zig").sumU8(b), 0 };
    }
    return @extern(*const fn (U8x16, U8x16) callconv(.c) U64x2, .{ .name = "llvm.x86.sse2.psad.bw" })(a, b);
}

inline fn psadBw256(a: U8x32, b: U8x32) U64x4 {
    return @extern(*const fn (U8x32, U8x32) callconv(.c) U64x4, .{ .name = "llvm.x86.avx2.psad.bw" })(a, b);
}

inline fn maddUb128(a: U8x16, b: I8x16) I16x8 {
    return @extern(*const fn (U8x16, I8x16) callconv(.c) I16x8, .{ .name = "llvm.x86.ssse3.pmadd.ub.sw.128" })(a, b);
}

inline fn maddUb256(comptime T: type, v: @Vector(32, T)) I16x16 {
    const f = @extern(*const fn (U8x32, I8x32) callconv(.c) I16x16, .{ .name = "llvm.x86.avx2.pmadd.ub.sw" });
    return if (comptime T == u8) f(v, @splat(1)) else f(@splat(1), v);
}

inline fn pmaddWd128(a: I16x8, b: I16x8) I32x4 {
    return @extern(*const fn (I16x8, I16x8) callconv(.c) I32x4, .{ .name = "llvm.x86.sse2.pmadd.wd" })(a, b);
}

inline fn pmaddWd256(a: I16x16, b: I16x16) I32x8 {
    return @extern(*const fn (I16x16, I16x16) callconv(.c) I32x8, .{ .name = "llvm.x86.avx2.pmadd.wd" })(a, b);
}

inline fn loadBiased16(comptime T: type, v: @Vector(16, T)) U8x16 {
    const raw: U8x16 = @bitCast(v);
    return if (T == i8) raw ^ @as(U8x16, @splat(0x80)) else raw;
}

inline fn loadBiased32(comptime T: type, v: @Vector(32, T)) U8x32 {
    const raw: U8x32 = @bitCast(v);
    return if (T == i8) raw ^ @as(U8x32, @splat(0x80)) else raw;
}

inline fn finishBiased(comptime T: type, sum_u64: u64, count: usize) u64 {
    return if (T == i8) sum_u64 -% (@as(u64, count) << 7) else sum_u64;
}

inline fn readU32(ptr: [*]const u8) u32 {
    return @as(*align(1) const u32, @ptrCast(ptr)).*;
}

inline fn readU64(ptr: [*]const u8) u64 {
    return @as(*align(1) const u64, @ptrCast(ptr)).*;
}

// Zero-loop short path for 0..15 bytes using overlapping XMM loads + prefix_masks.
inline fn sumUnder16(comptime T: type, ptr: [*]const T, len: usize) u64 {
    const p: [*]const u8 = @ptrCast(ptr);
    const zero16: U8x16 = @splat(0);
    if (len >= 8) {
        const raw: @Vector(16, T) = @bitCast(U64x2{ readU64(p + len - 8), readU64(p) });
        const b = loadBiased16(T, raw) & ~tail_x86.activeBytes(16, 16 - len);
        const s = psadBw128(zero16, b);
        return finishBiased(T, s[0] +% s[1], len);
    }
    if (len >= 4) {
        const raw: @Vector(16, T) = @bitCast(@Vector(4, u32){ 0, 0, readU32(p + len - 4), readU32(p) });
        const b = loadBiased16(T, raw) & ~tail_x86.activeBytes(16, 16 - len);
        const s = psadBw128(zero16, b);
        return finishBiased(T, s[0] +% s[1], len);
    }
    if (len == 0) return 0;
    const ext = struct {
        inline fn get(v: T) u64 {
            return if (T == i8) @bitCast(@as(i64, v)) else v;
        }
    }.get;
    const b0 = ext(ptr[0]);
    const b1 = if (len >= 2) ext(ptr[len >> 1]) else 0;
    const b2 = if (len >= 3) ext(ptr[len - 1]) else 0;
    return b0 +% b1 +% b2;
}

// Zero-loop 16..32 byte path using two overlapping 16B SSE2 loads + prefix_masks.
inline fn sum16To32Sse2(comptime T: type, src: []const T) u64 {
    const D16 = blocks.Block(T, .{ .fixed = 16 });
    const zero16: U8x16 = @splat(0);
    const b0 = loadBiased16(T, D16.load(src[0..16]));
    const b1 = loadBiased16(T, D16.load(src[src.len - 16 ..])) & ~tail_x86.activeBytes(16, 32 - src.len);
    const s = psadBw128(zero16, b0) +% psadBw128(zero16, b1);
    return finishBiased(T, s[0] +% s[1], src.len);
}

inline fn sumAvx2PmaddBlocks(comptime T: type, ptr: [*]const T, num_blocks: usize) u64 {
    const D32 = blocks.Block(T, .{ .fixed = 32 });
    const ones_i16: I16x16 = @splat(1);
    if (comptime T == u8) {
        const bias_u16: U16x16 = @splat(0x8000);
        var a0: U16x16 = @bitCast(maddUb256(u8, D32.load(ptr[0..32])));
        var a1: U16x16 = @bitCast(maddUb256(u8, D32.load(ptr[32..64])));
        var a2: U16x16 = @bitCast(maddUb256(u8, D32.load(ptr[64..96])));
        var a3: U16x16 = @bitCast(maddUb256(u8, D32.load(ptr[96..128])));
        var p = ptr + 128;
        for (1..num_blocks) |_| {
            a0 +%= @bitCast(maddUb256(u8, D32.load(p[0..32])));
            a1 +%= @bitCast(maddUb256(u8, D32.load(p[32..64])));
            a2 +%= @bitCast(maddUb256(u8, D32.load(p[64..96])));
            a3 +%= @bitCast(maddUb256(u8, D32.load(p[96..128])));
            p += 128;
        }
        const s0 = pmaddWd256(@bitCast(a0 ^ bias_u16), ones_i16);
        const s1 = pmaddWd256(@bitCast(a1 ^ bias_u16), ones_i16);
        const s2 = pmaddWd256(@bitCast(a2 ^ bias_u16), ones_i16);
        const s3 = pmaddWd256(@bitCast(a3 ^ bias_u16), ones_i16);
        const signed_part: i64 = @reduce(.Add, (s0 +% s1) +% (s2 +% s3));
        return @as(u64, @bitCast(signed_part)) +% (1 << 21);
    } else {
        var a0: I16x16 = maddUb256(i8, D32.load(ptr[0..32]));
        var a1: I16x16 = maddUb256(i8, D32.load(ptr[32..64]));
        var a2: I16x16 = maddUb256(i8, D32.load(ptr[64..96]));
        var a3: I16x16 = maddUb256(i8, D32.load(ptr[96..128]));
        var p = ptr + 128;
        for (1..num_blocks) |_| {
            a0 +%= maddUb256(i8, D32.load(p[0..32]));
            a1 +%= maddUb256(i8, D32.load(p[32..64]));
            a2 +%= maddUb256(i8, D32.load(p[64..96]));
            a3 +%= maddUb256(i8, D32.load(p[96..128]));
            p += 128;
        }
        const s0 = pmaddWd256(a0, ones_i16);
        const s1 = pmaddWd256(a1, ones_i16);
        const s2 = pmaddWd256(a2, ones_i16);
        const s3 = pmaddWd256(a3, ones_i16);
        return @bitCast(@as(i64, @reduce(.Add, (s0 +% s1) +% (s2 +% s3))));
    }
}

fn sumAvx2PmaddUb(comptime T: type, src: []const T) align(64) u64 {
    const D32 = blocks.Block(T, .{ .fixed = 32 });
    const ones_i16: I16x16 = @splat(1);
    var total: u64 = 0;
    var offset: usize = 0;

    while (src.len - offset >= 128) {
        const num_blocks: usize = @min((src.len - offset) >> 7, 128);
        total +%= sumAvx2PmaddBlocks(T, src.ptr + offset, num_blocks);
        offset += num_blocks << 7;
    }
    if ((src.len & 127) != 0) {
        var tail16: I16x16 = @splat(0);
        if ((src.len & 64) != 0) {
            tail16 +%= maddUb256(T, D32.load(src[offset..])) +% maddUb256(T, D32.load(src[offset + 32 ..]));
            offset += 64;
        }
        if ((src.len & 32) != 0) {
            tail16 +%= maddUb256(T, D32.load(src[offset..]));
        }
        const rem = src.len & 31;
        if (rem != 0) {
            const raw: U8x32 = @bitCast(D32.load(src[src.len - 32 ..]));
            const masked: D32.V = @bitCast(raw & ~tail_x86.activeBytes(32, 32 - rem));
            tail16 +%= maddUb256(T, masked);
        }
        total +%= @bitCast(@as(i64, @reduce(.Add, pmaddWd256(tail16, ones_i16))));
    }
    return total;
}

// Low-latency AVX2 short/medium path using VPSADBW directly.
fn sumAvx2Psad(comptime T: type, src: []const T) u64 {
    if (src.len <= 32) {
        var r = if (src.len < 16) sumUnder16(T, src.ptr, src.len) else sum16To32Sse2(T, src);
        asm volatile (""
            : [r] "+r" (r),
        );
        return r;
    }
    const D32 = blocks.Block(T, .{ .fixed = 32 });
    const zero32: U8x32 = @splat(0);
    if (src.len <= 64) {
        const b0 = loadBiased32(T, D32.load(src[0..32]));
        const b1 = loadBiased32(T, D32.load(src[src.len - 32 ..])) & ~tail_x86.activeBytes(32, 64 - src.len);
        const s = psadBw256(zero32, b0) +% psadBw256(zero32, b1);
        return finishBiased(T, @reduce(.Add, s), src.len);
    }
    var a0 = psadBw256(zero32, loadBiased32(T, D32.load(src[0..32])));
    var a1 = psadBw256(zero32, loadBiased32(T, D32.load(src[32..64])));
    var combined: U64x4 = undefined;
    if (src.len >= 128) {
        var a2 = psadBw256(zero32, loadBiased32(T, D32.load(src[64..96])));
        var a3 = psadBw256(zero32, loadBiased32(T, D32.load(src[96..128])));
        if (src.len > 128) {
            var offset: usize = 128;
            const bulk_end = src.len & ~@as(usize, 127);
            while (offset < bulk_end) {
                a0 +%= psadBw256(zero32, loadBiased32(T, D32.load(src[offset..])));
                a1 +%= psadBw256(zero32, loadBiased32(T, D32.load(src[offset + 32 ..])));
                a2 +%= psadBw256(zero32, loadBiased32(T, D32.load(src[offset + 64 ..])));
                a3 +%= psadBw256(zero32, loadBiased32(T, D32.load(src[offset + 96 ..])));
                offset += 128;
                asm volatile (""
                    : [off] "+r" (offset),
                );
            }
            if ((src.len & 127) != 0) {
                if ((src.len & 64) != 0) {
                    a0 +%= psadBw256(zero32, loadBiased32(T, D32.load(src[offset..])));
                    a1 +%= psadBw256(zero32, loadBiased32(T, D32.load(src[offset + 32 ..])));
                    offset += 64;
                }
                if ((src.len & 32) != 0) {
                    a2 +%= psadBw256(zero32, loadBiased32(T, D32.load(src[offset..])));
                }
                const rem = src.len & 31;
                if (rem != 0) {
                    const tail = loadBiased32(T, D32.load(src[src.len - 32 ..])) & ~tail_x86.activeBytes(32, 32 - rem);
                    a3 +%= psadBw256(zero32, tail);
                }
            }
        }
        combined = (a0 +% a1) +% (a2 +% a3);
    } else {
        if ((src.len & 32) != 0) {
            a0 +%= psadBw256(zero32, loadBiased32(T, D32.load(src[64..96])));
        }
        const rem = src.len & 31;
        if (rem != 0) {
            const tail = loadBiased32(T, D32.load(src[src.len - 32 ..])) & ~tail_x86.activeBytes(32, 32 - rem);
            a1 +%= psadBw256(zero32, tail);
        }
        combined = a0 +% a1;
    }
    return finishBiased(T, @reduce(.Add, combined), src.len);
}

inline fn sumSsse3PmaddBlocksI8(ptr: [*]const i8, num_blocks: usize) u64 {
    const D16 = blocks.Block(i8, .{ .fixed = 16 });
    const ones_u8: U8x16 = @splat(1);
    const ones_i16: I16x8 = @splat(1);
    var a0: I16x8 = maddUb128(ones_u8, D16.load(ptr[0..16]));
    var a1: I16x8 = maddUb128(ones_u8, D16.load(ptr[16..32]));
    var a2: I16x8 = maddUb128(ones_u8, D16.load(ptr[32..48]));
    var a3: I16x8 = maddUb128(ones_u8, D16.load(ptr[48..64]));
    var p = ptr + 64;
    for (1..num_blocks) |_| {
        a0 +%= maddUb128(ones_u8, D16.load(p[0..16]));
        a1 +%= maddUb128(ones_u8, D16.load(p[16..32]));
        a2 +%= maddUb128(ones_u8, D16.load(p[32..48]));
        a3 +%= maddUb128(ones_u8, D16.load(p[48..64]));
        p += 64;
    }
    const s0 = pmaddWd128(a0, ones_i16);
    const s1 = pmaddWd128(a1, ones_i16);
    const s2 = pmaddWd128(a2, ones_i16);
    const s3 = pmaddWd128(a3, ones_i16);
    return @bitCast(@as(i64, @reduce(.Add, (s0 +% s1) +% (s2 +% s3))));
}

// High-throughput SSSE3 i8 path (x86_64_v2, >= 512 bytes) using PMADDUBSW + PMADDWD.
fn sumSsse3PmaddUbI8(src: []const i8) align(64) u64 {
    const D16 = blocks.Block(i8, .{ .fixed = 16 });
    const ones_u8: U8x16 = @splat(1);
    const ones_i16: I16x8 = @splat(1);
    var total: u64 = 0;
    var offset: usize = 0;

    while (src.len - offset >= 64) {
        const num_blocks: usize = @min((src.len - offset) >> 6, 128);
        total +%= sumSsse3PmaddBlocksI8(src.ptr + offset, num_blocks);
        offset += num_blocks << 6;
    }
    if ((src.len & 63) != 0) {
        var tail16: I16x8 = @splat(0);
        if ((src.len & 32) != 0) {
            tail16 +%= maddUb128(ones_u8, D16.load(src[offset..])) +% maddUb128(ones_u8, D16.load(src[offset + 16 ..]));
            offset += 32;
        }
        if ((src.len & 16) != 0) {
            tail16 +%= maddUb128(ones_u8, D16.load(src[offset..]));
        }
        const rem = src.len & 15;
        if (rem != 0) {
            const raw: U8x16 = @bitCast(D16.load(src[src.len - 16 ..]));
            const masked: I8x16 = @bitCast(raw & ~tail_x86.activeBytes(16, 16 - rem));
            tail16 +%= maddUb128(ones_u8, masked);
        }
        total +%= @bitCast(@as(i64, @reduce(.Add, pmaddWd128(tail16, ones_i16))));
    }
    return total;
}

// Baseline SSE2 and x86_64_v2 short/medium path using pure SSE2 PSADBW (16 bytes/instr).
fn sumSse2Psad(comptime T: type, src: []const T) u64 {
    if (src.len <= 32) {
        if (src.len < 16) return sumUnder16(T, src.ptr, src.len);
        return sum16To32Sse2(T, src);
    }
    const D16 = blocks.Block(T, .{ .fixed = 16 });
    const zero16: U8x16 = @splat(0);
    var a0 = psadBw128(zero16, loadBiased16(T, D16.load(src[0..16])));
    var a1 = psadBw128(zero16, loadBiased16(T, D16.load(src[16..32])));
    var combined: U64x2 = undefined;
    if (src.len >= 64) {
        var a2 = psadBw128(zero16, loadBiased16(T, D16.load(src[32..48])));
        var a3 = psadBw128(zero16, loadBiased16(T, D16.load(src[48..64])));
        if (src.len > 64) {
            var offset: usize = 64;
            const bulk_end = src.len & ~@as(usize, 63);
            while (offset < bulk_end) {
                a0 +%= psadBw128(zero16, loadBiased16(T, D16.load(src[offset..])));
                a1 +%= psadBw128(zero16, loadBiased16(T, D16.load(src[offset + 16 ..])));
                a2 +%= psadBw128(zero16, loadBiased16(T, D16.load(src[offset + 32 ..])));
                a3 +%= psadBw128(zero16, loadBiased16(T, D16.load(src[offset + 48 ..])));
                offset += 64;
                asm volatile (""
                    : [off] "+r" (offset),
                );
            }
            if ((src.len & 63) != 0) {
                if ((src.len & 32) != 0) {
                    a0 +%= psadBw128(zero16, loadBiased16(T, D16.load(src[offset..])));
                    a1 +%= psadBw128(zero16, loadBiased16(T, D16.load(src[offset + 16 ..])));
                    offset += 32;
                }
                if ((src.len & 16) != 0) {
                    a2 +%= psadBw128(zero16, loadBiased16(T, D16.load(src[offset..])));
                }
                const rem = src.len & 15;
                if (rem != 0) {
                    const tail = loadBiased16(T, D16.load(src[src.len - 16 ..])) & ~tail_x86.activeBytes(16, 16 - rem);
                    a3 +%= psadBw128(zero16, tail);
                }
            }
        }
        combined = (a0 +% a1) +% (a2 +% a3);
    } else {
        if ((src.len & 16) != 0) {
            a0 +%= psadBw128(zero16, loadBiased16(T, D16.load(src[32..48])));
        }
        const rem = src.len & 15;
        if (rem != 0) {
            const tail = loadBiased16(T, D16.load(src[src.len - 16 ..])) & ~tail_x86.activeBytes(16, 16 - rem);
            a1 +%= psadBw128(zero16, tail);
        }
        combined = a0 +% a1;
    }
    return finishBiased(T, combined[0] +% combined[1], src.len);
}

const has_dotprod = has_neon and std.Target.aarch64.featureSetHas(builtin.cpu.features, .dotprod);

// High-throughput AArch64 NEON byte widening sum:
// - With DotProd (u8/i8): udot/sdot v.4s, v.16b, ones.16b accumulates 16 bytes into 4x32-bit lanes in 1 instruction.
// - Without DotProd (baseline NEON): uadalp/sadalp v.8h, v.16b accumulates 16 bytes into 8x16-bit lanes in 1 instruction.
inline fn dotAcc16(comptime T: type, acc: @Vector(4, if (T == u8) u32 else i32), v: @Vector(16, T)) @Vector(4, if (T == u8) u32 else i32) {
    const V4 = @Vector(4, if (T == u8) u32 else i32);
    const ones: @Vector(16, T) = @splat(1);
    var res = acc;
    if (comptime T == u8) {
        asm ("udot %[res].4s, %[v].16b, %[ones].16b"
            : [res] "+w" (res),
            : [v] "w" (v),
              [ones] "w" (ones),
        );
    } else {
        asm ("sdot %[res].4s, %[v].16b, %[ones].16b"
            : [res] "+w" (res),
            : [v] "w" (v),
              [ones] "w" (ones),
        );
    }
    return @as(V4, res);
}

inline fn adalp16(comptime T: type, acc: @Vector(8, if (T == u8) u16 else i16), v: @Vector(16, T)) @Vector(8, if (T == u8) u16 else i16) {
    var res = acc;
    if (comptime T == u8) {
        asm ("uadalp %[res].8h, %[v].16b"
            : [res] "+w" (res),
            : [v] "w" (v),
        );
    } else {
        asm ("sadalp %[res].8h, %[v].16b"
            : [res] "+w" (res),
            : [v] "w" (v),
        );
    }
    return res;
}

inline fn widen16To64(comptime T: type, v: @Vector(8, if (T == u8) u16 else i16)) u64 {
    if (comptime T == u8) {
        const w: @Vector(8, u32) = v;
        return @reduce(.Add, w);
    } else {
        const w: @Vector(8, i32) = v;
        return @bitCast(@as(i64, @reduce(.Add, w)));
    }
}

fn sumNeonBytes(comptime T: type, src: []const T) u64 {
    if (src.len <= 32) {
        if (src.len < 16) return sumUnder16(T, src.ptr, src.len);
        return sum16To32Sse2(T, src);
    }
    const D16 = blocks.Block(T, .{ .fixed = 16 });
    if (comptime has_dotprod) {
        const W = if (T == u8) u32 else i32;
        const V4 = @Vector(4, W);
        var total: u64 = 0;
        var offset: usize = 0;
        // Chunk at 65536 * 64 = 4 MiB blocks so 32-bit lanes never overflow (max 65536 * 4 * 255 < 2^26).
        while (src.len - offset >= 64) {
            const blocks64: usize = @min((src.len - offset) >> 6, @as(usize, 65536));
            var a0: V4 = @splat(0);
            var a1: V4 = @splat(0);
            var a2: V4 = @splat(0);
            var a3: V4 = @splat(0);
            const end = offset + blocks64 * 64;
            while (offset < end) : (offset += 64) {
                a0 = dotAcc16(T, a0, D16.load(src[offset..]));
                a1 = dotAcc16(T, a1, D16.load(src[offset + 16 ..]));
                a2 = dotAcc16(T, a2, D16.load(src[offset + 32 ..]));
                a3 = dotAcc16(T, a3, D16.load(src[offset + 48 ..]));
            }
            const s = (a0 +% a1) +% (a2 +% a3);
            if (comptime T == u8) {
                const w: @Vector(4, u64) = s;
                total +%= @reduce(.Add, w);
            } else {
                const w: @Vector(4, i64) = s;
                total +%= @bitCast(@reduce(.Add, w));
            }
        }
        var tail_acc: V4 = @splat(0);
        if ((src.len & 32) != 0) {
            tail_acc = dotAcc16(T, tail_acc, D16.load(src[offset..]));
            tail_acc = dotAcc16(T, tail_acc, D16.load(src[offset + 16 ..]));
            offset += 32;
        }
        if ((src.len & 16) != 0) {
            tail_acc = dotAcc16(T, tail_acc, D16.load(src[offset..]));
        }
        const rem = src.len & 15;
        if (rem != 0) {
            const raw: U8x16 = @bitCast(D16.load(src[src.len - 16 ..]));
            const masked: @Vector(16, T) = @bitCast(raw & ~tail_x86.activeBytes(16, 16 - rem));
            tail_acc = dotAcc16(T, tail_acc, masked);
        }
        if (comptime T == u8) {
            const w: @Vector(4, u64) = tail_acc;
            total +%= @reduce(.Add, w);
        } else {
            const w: @Vector(4, i64) = tail_acc;
            total +%= @bitCast(@reduce(.Add, w));
        }
        return total;
    }

    // Baseline NEON: uadalp/sadalp accumulates 16 bytes -> 8x16-bit lanes.
    // Max safe iterations before 16-bit overflow: 127 iterations (127 * 2 * 128 = 32512 <= 32767).
    const H = if (T == u8) u16 else i16;
    const V8 = @Vector(8, H);
    var total: u64 = 0;
    var offset: usize = 0;
    while (src.len - offset >= 64) {
        const blocks64: usize = @min((src.len - offset) >> 6, @as(usize, 127));
        var a0: V8 = @splat(0);
        var a1: V8 = @splat(0);
        var a2: V8 = @splat(0);
        var a3: V8 = @splat(0);
        const end = offset + blocks64 * 64;
        while (offset < end) : (offset += 64) {
            a0 = adalp16(T, a0, D16.load(src[offset..]));
            a1 = adalp16(T, a1, D16.load(src[offset + 16 ..]));
            a2 = adalp16(T, a2, D16.load(src[offset + 32 ..]));
            a3 = adalp16(T, a3, D16.load(src[offset + 48 ..]));
        }
        total +%= widen16To64(T, a0) +% widen16To64(T, a1) +% widen16To64(T, a2) +% widen16To64(T, a3);
    }
    var tail_acc: V8 = @splat(0);
    if ((src.len & 32) != 0) {
        tail_acc = adalp16(T, tail_acc, D16.load(src[offset..]));
        tail_acc = adalp16(T, tail_acc, D16.load(src[offset + 16 ..]));
        offset += 32;
    }
    if ((src.len & 16) != 0) {
        tail_acc = adalp16(T, tail_acc, D16.load(src[offset..]));
    }
    const rem = src.len & 15;
    if (rem != 0) {
        const raw: U8x16 = @bitCast(D16.load(src[src.len - 16 ..]));
        const masked: @Vector(16, T) = @bitCast(raw & ~tail_x86.activeBytes(16, 16 - rem));
        tail_acc = adalp16(T, tail_acc, masked);
    }
    return total +% widen16To64(T, tail_acc);
}
