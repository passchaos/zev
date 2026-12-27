//! Exact 24-bit little-endian packed stores (`3 * N` bytes, zero overhang).
const std = @import("std");
const builtin = @import("builtin");

const is_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const is_aarch64 = builtin.cpu.arch == .aarch64 and builtin.cpu.arch.endian() == .little and builtin.zig_backend == .stage2_llvm;
const has_neon = is_aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
const has_sse2 = (is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse2)) or has_neon;
const has_ssse3 = (is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3)) or has_neon;
const has_avx2 = is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

const Bytes16 = @Vector(16, u8);
const Bytes32 = @Vector(32, u8);
const Words2 = @Vector(2, u64);

/// Writes the low three bytes of four little-endian words via SSSE3 byte shuffle.
inline fn storeU24Le4(dst: [*]u8, words: @Vector(4, u32)) void {
    const mask: @Vector(16, i32) = .{ 0, 1, 2, 4, 5, 6, 8, 9, 10, 12, 13, 14, undefined, undefined, undefined, undefined };
    const packed_bytes = @shuffle(u8, @as(Bytes16, @bitCast(words)), undefined, mask);
    @as(*align(1) u64, @ptrCast(dst)).* = @as(Words2, @bitCast(packed_bytes))[0];
    @as(*align(1) u32, @ptrCast(dst + 8)).* = @as(@Vector(4, u32), @bitCast(packed_bytes))[2];
}

/// Writes the low three bytes of eight little-endian words via AVX2 byte shuffle.
inline fn storeU24Le8(dst: [*]u8, words: @Vector(8, u32)) void {
    const mask: Bytes32 = .{
        0, 1, 2, 4, 5,  6,  8,  9,  10,   12,   13,   14,   0x80, 0x80, 0x80, 0x80,
        5, 6, 8, 9, 10, 12, 13, 14, 0x80, 0x80, 0x80, 0x80, 0,    1,    2,    4,
    };
    const fragments: [2]@Vector(4, u32) = @bitCast(@import("../intrinsics/x86_avx2.zig").shuffleBytes(@bitCast(words), mask));
    const first = @shuffle(u32, fragments[0], fragments[1], [4]i32{ 0, 1, 2, ~@as(i32, 3) });
    const last = @shuffle(u32, fragments[1], undefined, [2]i32{ 0, 1 });
    @as(*align(1) Bytes16, @ptrCast(dst)).* = @bitCast(first);
    @as(*align(1) @Vector(2, u32), @ptrCast(dst + 16)).* = last;
}

/// SSE2 packing without byte shuffle: packs both 64-bit halves in parallel inside
/// one XMM register, then emits exact 8-byte + 4-byte stores.
inline fn storeU24Sse2(dst: [*]u8, words: @Vector(4, u32)) void {
    const v: Words2 = @bitCast(words);
    const p = (v & @as(Words2, @splat(0x00ff_ffff))) | ((v >> @splat(8)) & @as(Words2, @splat(0x00ff_ffff_000000)));
    const p01 = p[0];
    const p23 = p[1];
    @as(*align(1) u64, @ptrCast(dst)).* = p01 | (p23 << 48);
    @as(*align(1) u32, @ptrCast(dst + 8)).* = @truncate(p23 >> 16);
}

inline fn storeU24Le2(dst: [*]u8, words: @Vector(2, u32)) void {
    const quad: u64 = @bitCast(words);
    const packed_gpr = (quad & 0x00ff_ffff) | ((quad >> 8) & 0x00ff_ffff_000000);
    @as(*align(1) u32, @ptrCast(dst)).* = @truncate(packed_gpr);
    @as(*align(1) u16, @ptrCast(dst + 4)).* = @truncate(packed_gpr >> 32);
}

inline fn storeU24Le1(dst: [*]u8, words: @Vector(1, u32)) void {
    @as(*align(1) u16, @ptrCast(dst)).* = @truncate(words[0]);
    dst[2] = @truncate(words[0] >> 16);
}

pub fn u24Supported(comptime N: usize) bool {
    return has_sse2 and N >= 1;
}

pub fn storeU24(comptime N: usize, dst: [*]u8, words: @Vector(N, u32)) void {
    if (comptime N >= 8 and has_avx2) {
        const chunks: [N / 8]@Vector(8, u32) = @bitCast(words);
        inline for (0..N / 8) |i| storeU24Le8(dst + i * 24, chunks[i]);
        return;
    }
    if (comptime N >= 4 and has_ssse3) {
        const chunks: [N / 4]@Vector(4, u32) = @bitCast(words);
        inline for (0..N / 4) |i| storeU24Le4(dst + i * 12, chunks[i]);
        return;
    }
    if (comptime N >= 4) {
        const chunks: [N / 4]@Vector(4, u32) = @bitCast(words);
        inline for (0..N / 4) |i| storeU24Sse2(dst + i * 12, chunks[i]);
        return;
    }
    if (comptime N == 2) return storeU24Le2(dst, words);
    storeU24Le1(dst, words);
}
