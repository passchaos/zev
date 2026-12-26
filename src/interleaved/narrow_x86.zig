//! Fused x86 saturating-narrow interleaved stores and 24-bit little-endian
//! packing.
//!
//! Every entry point writes exactly the bytes its contract names: `storeNarrowSat`
//! writes `N * channels` elements and `storeU24` writes `3 * N` bytes. Nothing
//! here reads or writes outside that range, so callers may place the
//! destination flush against a guard page.

const std = @import("std");
const builtin = @import("builtin");
const u24_x86 = @import("u24_x86.zig");
const narrow3 = @import("narrow3_x86.zig");

pub const u24Supported = u24_x86.u24Supported;
pub const storeU24 = u24_x86.storeU24;

const is_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const has_sse2 = is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
const has_ssse3 = is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3);
const has_sse41 = is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_1);
const has_avx = is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx);
const has_avx2 = is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

const Bytes16 = @Vector(16, u8);
const Bytes32 = @Vector(32, u8);
const I16x8 = @Vector(8, i16);
const I16x16 = @Vector(16, i16);
const I32x4 = @Vector(4, i32);
const I32x8 = @Vector(8, i32);
const Words2 = @Vector(2, u64);
const Words4 = @Vector(4, u64);

// ---------------------------------------------------------------- intrinsics

inline fn packssdw128(a: I32x4, b: I32x4) I16x8 {
    return @extern(*const fn (I32x4, I32x4) callconv(.c) I16x8, .{ .name = "llvm.x86.sse2.packssdw.128" })(a, b);
}
inline fn packssdw256(a: I32x8, b: I32x8) I16x16 {
    return @extern(*const fn (I32x8, I32x8) callconv(.c) I16x16, .{ .name = "llvm.x86.avx2.packssdw" })(a, b);
}
inline fn packusdw128(a: I32x4, b: I32x4) I16x8 {
    return @extern(*const fn (I32x4, I32x4) callconv(.c) I16x8, .{ .name = "llvm.x86.sse41.packusdw" })(a, b);
}
inline fn packusdw256(a: I32x8, b: I32x8) I16x16 {
    return @extern(*const fn (I32x8, I32x8) callconv(.c) I16x16, .{ .name = "llvm.x86.avx2.packusdw" })(a, b);
}
inline fn packsswb128(a: I16x8, b: I16x8) Bytes16 {
    return @extern(*const fn (I16x8, I16x8) callconv(.c) Bytes16, .{ .name = "llvm.x86.sse2.packsswb.128" })(a, b);
}
inline fn packsswb256(a: I16x16, b: I16x16) Bytes32 {
    return @extern(*const fn (I16x16, I16x16) callconv(.c) Bytes32, .{ .name = "llvm.x86.avx2.packsswb" })(a, b);
}
inline fn packuswb128(a: I16x8, b: I16x8) Bytes16 {
    return @extern(*const fn (I16x8, I16x8) callconv(.c) Bytes16, .{ .name = "llvm.x86.sse2.packuswb.128" })(a, b);
}
inline fn packuswb256(a: I16x16, b: I16x16) Bytes32 {
    return @extern(*const fn (I16x16, I16x16) callconv(.c) Bytes32, .{ .name = "llvm.x86.avx2.packuswb" })(a, b);
}

inline fn unpackBytes(comptime V: type, comptime high: bool, a: V, b: V) V {
    return unpackAny(V, if (high) "punpckhbw" else "punpcklbw", a, b);
}
inline fn unpackWords(comptime V: type, comptime high: bool, a: V, b: V) V {
    return unpackAny(V, if (high) "punpckhwd" else "punpcklwd", a, b);
}
inline fn unpackDwords(comptime V: type, comptime high: bool, a: V, b: V) V {
    return unpackAny(V, if (high) "punpckhdq" else "punpckldq", a, b);
}

inline fn unpackAny(comptime V: type, comptime mnemonic: []const u8, a: V, b: V) V {
    if (comptime V == Bytes32 or has_avx) {
        return asm ("v" ++ mnemonic ++ " %[b], %[a], %[r]"
            : [r] "=x" (-> V),
            : [a] "x" (a),
              [b] "x" (b),
        );
    }
    var result = a;
    asm (mnemonic ++ " %[b], %[r]"
        : [r] "+x" (result),
        : [b] "x" (b),
    );
    return result;
}

// ------------------------------------------------------------------- clamps

inline fn clampUnsignedTop(comptime n: usize, value: @Vector(n / 4, u32)) @Vector(n / 4, i32) {
    const bytes: @Vector(n, u8) = @bitCast(value);
    const limit: @Vector(n, u8) = @bitCast(@as(@Vector(n / 4, u32), @splat(0x7fff_ffff)));
    return @bitCast(@min(bytes, limit));
}

inline fn clampUnsignedU16(comptime n: usize, comptime limit: u16, value: @Vector(n / 2, u16)) @Vector(n / 2, i16) {
    const bytes: @Vector(n, u8) = @bitCast(value);
    const bounds: @Vector(n, u8) = @bitCast(@as(@Vector(n / 2, u16), @splat(limit)));
    return @bitCast(@min(bytes, bounds));
}

// -------------------------------------------------------------------- masks

fn quadMask(comptime n: usize) @Vector(n, i32) {
    const pattern = [16]i32{ 0, 4, 8, 12, 1, 5, 9, 13, 2, 6, 10, 14, 3, 7, 11, 15 };
    var mask: [n]i32 = undefined;
    for (&mask, 0..) |*slot, i| slot.* = pattern[i % 16] + @as(i32, @intCast(i / 16 * 16));
    return mask;
}

/// Lane-local byte interleave of `[a0..a3 b0..b3 a4..a7 b4..b7]`.
fn pairQuadByteMask(comptime n: usize) @Vector(n, i32) {
    const pattern = [16]i32{ 0, 4, 1, 5, 2, 6, 3, 7, 8, 12, 9, 13, 10, 14, 11, 15 };
    var mask: [n]i32 = undefined;
    for (&mask, 0..) |*slot, i| slot.* = pattern[i % 16] + @as(i32, @intCast(i / 16 * 16));
    return mask;
}

fn pairByteMask(comptime n: usize) @Vector(n, i32) {
    var mask: [n]i32 = undefined;
    for (&mask, 0..) |*slot, i| {
        const k = i % 16;
        slot.* = @intCast(i / 16 * 16 + k / 2 + (k % 2) * 8);
    }
    return mask;
}

fn pairWordMask(comptime n: usize) @Vector(n, i32) {
    var mask: [n]i32 = undefined;
    for (&mask, 0..) |*slot, i| {
        const k = i % 16;
        slot.* = @intCast(i / 16 * 16 + k / 4 * 2 + k % 2 + (if (k % 4 < 2) 0 else 8));
    }
    return mask;
}

fn halfMask(comptime n: usize, comptime high: bool) @Vector(n / 2, i32) {
    var mask: [n / 2]i32 = undefined;
    for (&mask, 0..) |*slot, i| slot.* = @intCast(if (high) i + n / 2 else i);
    return mask;
}

inline fn storeBytes(dst: [*]u8, offset: usize, value: anytype) void {
    @as(*align(1) @TypeOf(value), @ptrCast(dst + offset)).* = value;
}

inline fn widen32(comptime T: type, comptime n: usize, value: @Vector(n, T)) @Vector(n, i32) {
    return if (T == u32) clampUnsignedTop(n * 4, value) else value;
}

/// For 32->8 narrowing, raw `PACKSSDW` maps `u32 <= 255` to `0x0000..0x00ff` and
/// every `u32 > 255` (including `>= 2^31`) to unsigned `0x0100..0xffff`, so one
/// post-pack `PMINUB` replaces two pre-pack clamps.
pub inline fn satWords32ForByte(comptime T: type, comptime U: type, comptime n: usize, a: @Vector(n, T), b: @Vector(n, T)) @Vector(2 * n, i16) {
    const raw = if (n == 4) packssdw128(@bitCast(a), @bitCast(b)) else packssdw256(@bitCast(a), @bitCast(b));
    if (comptime T == i32) return raw;
    return clampUnsignedU16(4 * n, if (U == u8) 0x01ff else 0x7fff, @bitCast(raw));
}

pub inline fn satWords32(comptime T: type, comptime U: type, comptime n: usize, a: @Vector(n, T), b: @Vector(n, T)) @Vector(2 * n, i16) {
    if (comptime @bitSizeOf(U) == 16 and U == u16) {
        return if (n == 4) packusdw128(widen32(T, 4, a), widen32(T, 4, b)) else packusdw256(widen32(T, 8, a), widen32(T, 8, b));
    }
    if (comptime has_sse41 and @bitSizeOf(U) == 16 and T == u32 and U == i16) {
        const raw = if (n == 4) packssdw128(@bitCast(a), @bitCast(b)) else packssdw256(@bitCast(a), @bitCast(b));
        const U16V = @Vector(2 * n, u16);
        return @intCast(@min(@as(U16V, @bitCast(raw)), @as(U16V, @splat(0x7fff))));
    }
    return if (n == 4) packssdw128(widen32(T, 4, a), widen32(T, 4, b)) else packssdw256(widen32(T, 8, a), widen32(T, 8, b));
}

pub inline fn satBytes(comptime U: type, comptime n: usize, a: @Vector(n, i16), b: @Vector(n, i16)) @Vector(2 * n, u8) {
    if (comptime U == u8) {
        return if (n == 8) packuswb128(a, b) else packuswb256(a, b);
    }
    return if (n == 8) packsswb128(a, b) else packsswb256(a, b);
}

pub inline fn satWords16(comptime T: type, comptime U: type, comptime n: usize, value: @Vector(n, T)) @Vector(n, i16) {
    if (comptime T == i16) return value;
    return clampUnsignedU16(n * 2, if (U == u8) 0x01ff else 0x7fff, value);
}

inline fn interleave4(comptime V: type, b02: V, b13: V) [2]V {
    const low = unpackBytes(V, false, b02, b13);
    const high = unpackBytes(V, true, b02, b13);
    return .{ unpackWords(V, false, low, high), unpackWords(V, true, low, high) };
}

inline fn interleave4Words(comptime V: type, w02: V, w13: V) [2]V {
    const low = unpackWords(V, false, w02, w13);
    const high = unpackWords(V, true, w02, w13);
    return .{ unpackDwords(V, false, low, high), unpackDwords(V, true, low, high) };
}

// ------------------------------------------------------ 4-channel specializations

fn store4x32To8(comptime T: type, comptime U: type, comptime N: usize, dst: [*]u8, values: [4]@Vector(N, T)) void {
    if (comptime has_avx2 and N >= 8) {
        const chunks: [4][N / 8]@Vector(8, T) = .{
            @bitCast(values[0]), @bitCast(values[1]), @bitCast(values[2]), @bitCast(values[3]),
        };
        inline for (0..N / 8) |i| {
            const low = satBytes(U, 16, satWords32(T, U, 8, chunks[0][i], chunks[1][i]), satWords32(T, U, 8, chunks[2][i], chunks[3][i]));
            storeBytes(dst, i * 32, @shuffle(u8, low, undefined, quadMask(32)));
        }
        return;
    }
    const quarters: [4][N / 4]@Vector(4, T) = .{
        @bitCast(values[0]), @bitCast(values[1]), @bitCast(values[2]), @bitCast(values[3]),
    };
    if (comptime has_ssse3) {
        inline for (0..N / 4) |i| {
            const low = satBytes(U, 8, satWords32ForByte(T, U, 4, quarters[0][i], quarters[1][i]), satWords32ForByte(T, U, 4, quarters[2][i], quarters[3][i]));
            storeBytes(dst, i * 16, @shuffle(u8, low, undefined, quadMask(16)));
        }
        return;
    }
    const quads = N / 4;
    inline for (0..(quads + 1) / 2) |i| {
        const upper = if (comptime 2 * i + 1 < quads) 2 * i + 1 else 2 * i;
        var words: [4]I16x8 = undefined;
        inline for (0..4) |channel| words[channel] = satWords32ForByte(T, U, 4, quarters[channel][2 * i], quarters[channel][upper]);
        const groups = interleave4(Bytes16, satBytes(U, 8, words[0], words[2]), satBytes(U, 8, words[1], words[3]));
        storeBytes(dst, i * 32, groups[0]);
        if (comptime 2 * i + 1 < quads) storeBytes(dst, i * 32 + 16, groups[1]);
    }
}

fn store4x32To16(comptime T: type, comptime U: type, comptime N: usize, dst: [*]u8, values: [4]@Vector(N, T)) void {
    const chunks: [4][N / 8]@Vector(8, T) = .{
        @bitCast(values[0]), @bitCast(values[1]), @bitCast(values[2]), @bitCast(values[3]),
    };
    inline for (0..N / 8) |i| {
        const w02: Bytes32 = @bitCast(satWords32(T, U, 8, chunks[0][i], chunks[2][i]));
        const w13: Bytes32 = @bitCast(satWords32(T, U, 8, chunks[1][i], chunks[3][i]));
        const groups = interleave4Words(Bytes32, w02, w13);
        storeBytes(dst, i * 64 + 0, @shuffle(u8, groups[0], undefined, halfMask(32, false)));
        storeBytes(dst, i * 64 + 16, @shuffle(u8, groups[1], undefined, halfMask(32, false)));
        storeBytes(dst, i * 64 + 32, @shuffle(u8, groups[0], undefined, halfMask(32, true)));
        storeBytes(dst, i * 64 + 48, @shuffle(u8, groups[1], undefined, halfMask(32, true)));
    }
}

fn store4x16To8(comptime T: type, comptime U: type, comptime N: usize, dst: [*]u8, values: [4]@Vector(N, T)) void {
    if (comptime has_avx2 and N >= 16) {
        const chunks: [4][N / 16]@Vector(16, T) = .{
            @bitCast(values[0]), @bitCast(values[1]), @bitCast(values[2]), @bitCast(values[3]),
        };
        inline for (0..N / 16) |i| {
            const groups = interleave4(Bytes32, satBytes(U, 16, satWords16(T, U, 16, chunks[0][i]), satWords16(T, U, 16, chunks[2][i])), satBytes(U, 16, satWords16(T, U, 16, chunks[1][i]), satWords16(T, U, 16, chunks[3][i])));
            storeBytes(dst, i * 64, @shuffle(u8, groups[0], undefined, halfMask(32, false)));
            storeBytes(dst, i * 64 + 16, @shuffle(u8, groups[1], undefined, halfMask(32, false)));
            storeBytes(dst, i * 64 + 32, @shuffle(u8, groups[0], undefined, halfMask(32, true)));
            storeBytes(dst, i * 64 + 48, @shuffle(u8, groups[1], undefined, halfMask(32, true)));
        }
        return;
    }
    const chunks: [4][N / 8]@Vector(8, T) = .{
        @bitCast(values[0]), @bitCast(values[1]), @bitCast(values[2]), @bitCast(values[3]),
    };
    inline for (0..N / 8) |i| {
        const groups = interleave4(Bytes16, satBytes(U, 8, satWords16(T, U, 8, chunks[0][i]), satWords16(T, U, 8, chunks[2][i])), satBytes(U, 8, satWords16(T, U, 8, chunks[1][i]), satWords16(T, U, 8, chunks[3][i])));
        storeBytes(dst, i * 32, groups[0]);
        storeBytes(dst, i * 32 + 16, groups[1]);
    }
}

// ------------------------------------------------------ 2-channel specializations

fn store2x32To8(comptime T: type, comptime U: type, comptime N: usize, dst: [*]u8, values: [2]@Vector(N, T)) void {
    const chunks: [2][N / 16][2]@Vector(8, T) = .{ @bitCast(values[0]), @bitCast(values[1]) };
    inline for (0..N / 16) |i| {
        const w0 = satWords32ForByte(T, U, 8, chunks[0][i][0], chunks[1][i][0]);
        const w1 = satWords32ForByte(T, U, 8, chunks[0][i][1], chunks[1][i][1]);
        const shuf = @shuffle(u8, satBytes(U, 16, w0, w1), undefined, pairQuadByteMask(32));
        const ordered: Bytes32 = @bitCast(@shuffle(u64, @as(Words4, @bitCast(shuf)), undefined, [4]i32{ 0, 2, 1, 3 }));
        storeBytes(dst, i * 32, ordered);
    }
}

fn store2x16To8(comptime T: type, comptime U: type, comptime N: usize, dst: [*]u8, values: [2]@Vector(N, T)) void {
    if (comptime has_avx2 and N >= 16) {
        const chunks: [2][N / 16]@Vector(16, T) = .{ @bitCast(values[0]), @bitCast(values[1]) };
        inline for (0..N / 16) |i| {
            const bytes = satBytes(U, 16, satWords16(T, U, 16, chunks[0][i]), satWords16(T, U, 16, chunks[1][i]));
            storeBytes(dst, i * 32, @shuffle(u8, bytes, undefined, pairByteMask(32)));
        }
        return;
    }
    const chunks: [2][N / 8]@Vector(8, T) = .{ @bitCast(values[0]), @bitCast(values[1]) };
    inline for (0..N / 8) |i| {
        const bytes = satBytes(U, 8, satWords16(T, U, 8, chunks[0][i]), satWords16(T, U, 8, chunks[1][i]));
        storeBytes(dst, i * 16, @shuffle(u8, bytes, undefined, pairByteMask(16)));
    }
}

fn store2x32To16(comptime T: type, comptime U: type, comptime N: usize, dst: [*]u8, values: [2]@Vector(N, T)) void {
    if (comptime has_avx2 and N >= 8) {
        const chunks: [2][N / 8]@Vector(8, T) = .{ @bitCast(values[0]), @bitCast(values[1]) };
        inline for (0..N / 8) |i| {
            const words: Bytes32 = @bitCast(satWords32(T, U, 8, chunks[0][i], chunks[1][i]));
            storeBytes(dst, i * 32, @shuffle(u8, words, undefined, pairWordMask(32)));
        }
        return;
    }
    const chunks: [2][N / 4]@Vector(4, T) = .{ @bitCast(values[0]), @bitCast(values[1]) };
    inline for (0..N / 4) |i| {
        const words: Bytes16 = @bitCast(satWords32(T, U, 4, chunks[0][i], chunks[1][i]));
        storeBytes(dst, i * 16, @shuffle(u8, words, undefined, pairWordMask(16)));
    }
}

// ------------------------------------------------------------------- dispatch

pub fn narrowSupported(comptime T: type, comptime U: type, comptime N: usize, comptime channels: usize) bool {
    if (!has_sse2) return false;
    if (@typeInfo(T) != .int or @typeInfo(U) != .int) return false;
    const source_bits = @bitSizeOf(T);
    const target_bits = @bitSizeOf(U);
    if (target_bits >= source_bits) return false;
    if (channels == 3) return narrow3.supported(T, U, N);
    if (channels == 4 and source_bits == 32 and target_bits == 8) return N >= 4;
    if (channels == 4 and source_bits == 32 and target_bits == 16) return has_avx2 and N >= 8;
    if (channels == 4 and source_bits == 16 and target_bits == 8) return N >= 8;
    if (channels == 2 and source_bits == 32 and target_bits == 8) return has_avx2 and N >= 16;
    if (channels == 2 and source_bits == 16 and target_bits == 8) return N >= 8 and has_ssse3;
    if (channels == 2 and source_bits == 32 and target_bits == 16) return N >= 4 and has_ssse3 and (has_sse41 or U == i16);
    return false;
}

pub fn storeNarrowSat(comptime T: type, comptime U: type, comptime N: usize, comptime channels: usize, dst: [*]U, values: [channels]@Vector(N, T)) void {
    const bytes: [*]u8 = @ptrCast(dst);
    if (comptime channels == 3) {
        narrow3.store3(T, U, N, bytes, values);
    } else if (comptime channels == 4 and @bitSizeOf(T) == 32 and @bitSizeOf(U) == 8) {
        store4x32To8(T, U, N, bytes, values);
    } else if (comptime channels == 4 and @bitSizeOf(T) == 32) {
        store4x32To16(T, U, N, bytes, values);
    } else if (comptime channels == 4) {
        store4x16To8(T, U, N, bytes, values);
    } else if (comptime channels == 2 and @bitSizeOf(T) == 32 and @bitSizeOf(U) == 8) {
        store2x32To8(T, U, N, bytes, values);
    } else if (comptime channels == 2 and @bitSizeOf(T) == 16) {
        store2x16To8(T, U, N, bytes, values);
    } else {
        store2x32To16(T, U, N, bytes, values);
    }
}
