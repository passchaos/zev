//! Fused x86 saturating-narrow interleaved stores and 24-bit little-endian
//! packing.
//!
//! Every entry point writes exactly the bytes its contract names: `store`
//! writes `N * channels` elements and `storeU24` writes `3 * N` bytes. Nothing
//! here reads or writes outside that range, so callers may place the
//! destination flush against a guard page.
//!
//! The fused paths narrow two channels per saturation step, which both applies
//! saturation and groups channels inside every 128-bit lane. Because the
//! `PACK*DW`/`PACK*WB` family and the byte/word unpacks are all lane-local, the
//! interleave never needs a cross-lane permutation.

const std = @import("std");
const builtin = @import("builtin");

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

/// Pinned `PUNPCK{L,H}{BW,WD}`. Left to `@shuffle`, LLVM rewrites these
/// lane-local interleaves into byte-widen plus re-narrow triplets, or into
/// broadcast plus PSHUFB pairs, which cost two to three times as many
/// operations for the same result.
inline fn unpackBytes(comptime V: type, comptime high: bool, a: V, b: V) V {
    return unpackAny(V, if (high) "punpckhbw" else "punpcklbw", a, b);
}

inline fn unpackWords(comptime V: type, comptime high: bool, a: V, b: V) V {
    return unpackAny(V, if (high) "punpckhwd" else "punpcklwd", a, b);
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

/// `PMINUB` clamps the top byte of every unsigned lane and leaves the low three
/// bytes alone. For `u32` sources this bounds values by 0x7fff_ffff, which is
/// above every narrow target maximum, so `PACKSSDW`/`PACKUSDW` then saturates
/// exactly like a direct conversion of the original value.
inline fn clampUnsignedTop(comptime n: usize, value: @Vector(n / 4, u32)) @Vector(n / 4, i32) {
    const bytes: @Vector(n, u8) = @bitCast(value);
    const limit: @Vector(n, u8) = @bitCast(@as(@Vector(n / 4, u32), @splat(0x7fff_ffff)));
    return @bitCast(@min(bytes, limit));
}

/// Bounds `u16` lanes by `limit` so `PACKUSWB`/`PACKSSWB` reproduces a direct
/// `u16` -> `u8`/`i8` saturation: any value above the byte maximum stays in
/// 256..511 (or 0x80..0x7fff) and is therefore still positive as `i16`.
inline fn clampUnsignedU16(comptime n: usize, comptime limit: u16, value: @Vector(n / 2, u16)) @Vector(n / 2, i16) {
    const bytes: @Vector(n, u8) = @bitCast(value);
    const bounds: @Vector(n, u8) = @bitCast(@as(@Vector(n / 2, u16), @splat(limit)));
    return @bitCast(@min(bytes, bounds));
}

// -------------------------------------------------------------------- masks

inline fn maskOf(comptime n: usize, comptime bytes: [n]i32) @Vector(n, i32) {
    return bytes;
}

/// Lane-local four-channel byte transpose of `[a0..a3 b0..b3 c0..c3 d0..d3]`.
fn quadMask(comptime n: usize) @Vector(n, i32) {
    const pattern = [16]i32{ 0, 4, 8, 12, 1, 5, 9, 13, 2, 6, 10, 14, 3, 7, 11, 15 };
    var mask: [n]i32 = undefined;
    for (&mask, 0..) |*slot, i| slot.* = pattern[i % 16] + @as(i32, @intCast(i / 16 * 16));
    return mask;
}

/// Lane-local byte interleave of `[ch0 x8, ch1 x8]`.
fn pairByteMask(comptime n: usize) @Vector(n, i32) {
    var mask: [n]i32 = undefined;
    for (&mask, 0..) |*slot, i| {
        const k = i % 16;
        slot.* = @intCast(i / 16 * 16 + k / 2 + (k % 2) * 8);
    }
    return mask;
}

/// Lane-local word interleave of `[ch0 x4, ch1 x4]`.
fn pairWordMask(comptime n: usize) @Vector(n, i32) {
    var mask: [n]i32 = undefined;
    for (&mask, 0..) |*slot, i| {
        const k = i % 16;
        slot.* = @intCast(i / 16 * 16 + k / 4 * 2 + k % 2 + (if (k % 4 < 2) 0 else 8));
    }
    return mask;
}

/// Selects the low or high 128-bit half of a 256-bit register.
fn halfMask(comptime n: usize, comptime high: bool) @Vector(n / 2, i32) {
    var mask: [n / 2]i32 = undefined;
    for (&mask, 0..) |*slot, i| slot.* = @intCast(if (high) i + n / 2 else i);
    return mask;
}

inline fn swapHalvesOf(value: anytype) @TypeOf(value) {
    const n = @typeInfo(@TypeOf(value)).vector.len;
    const mask: @Vector(n, i32) = comptime blk: {
        var indices: [n]i32 = undefined;
        for (&indices, 0..) |*slot, i| slot.* = @intCast((i + n / 2) % n);
        break :blk indices;
    };
    return @shuffle(u8, value, undefined, mask);
}

inline fn storeBytes(dst: [*]u8, offset: usize, value: anytype) void {
    @as(*align(1) @TypeOf(value), @ptrCast(dst + offset)).* = value;
}

// ------------------------------------------------------------ 32-bit to 8-bit

/// Reinterprets 32-bit lanes for `PACK*DW` so its saturation matches a direct
/// 32-bit -> narrow conversion.
inline fn widen32(comptime T: type, comptime n: usize, value: @Vector(n, T)) @Vector(n, i32) {
    return if (T == u32) clampUnsignedTop(n * 4, value) else value;
}

/// Saturating 32-bit -> 16-bit stage whose result is exact after `PACK*WB`.
inline fn satWords32(comptime T: type, comptime U: type, comptime n: usize, a: @Vector(n, T), b: @Vector(n, T)) @Vector(2 * n, i16) {
    if (comptime @bitSizeOf(U) == 16 and U == u16) {
        // PACKUSDW maps negative dwords to zero on its own.
        return if (n == 4) packusdw128(widen32(T, 4, a), widen32(T, 4, b)) else packusdw256(widen32(T, 8, a), widen32(T, 8, b));
    }
    return if (n == 4) packssdw128(widen32(T, 4, a), widen32(T, 4, b)) else packssdw256(widen32(T, 8, a), widen32(T, 8, b));
}

/// Byte pack for one channel pair; `PACK*WB` is lane-local on both widths.
inline fn satBytes(comptime U: type, comptime n: usize, a: @Vector(n, i16), b: @Vector(n, i16)) @Vector(2 * n, u8) {
    if (comptime U == u8) {
        return if (n == 8) packuswb128(a, b) else packuswb256(a, b);
    }
    return if (n == 8) packsswb128(a, b) else packsswb256(a, b);
}

fn store4x32To8(comptime T: type, comptime U: type, comptime N: usize, dst: [*]u8, values: [4]@Vector(N, T)) void {
    if (comptime has_avx2 and N >= 8) {
        const chunks: [4][N / 8]@Vector(8, T) = .{
            @bitCast(values[0]), @bitCast(values[1]), @bitCast(values[2]), @bitCast(values[3]),
        };
        inline for (0..N / 8) |i| {
            // Each lane holds four frames of all four channels.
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
            const low = satBytes(U, 8, satWords32(T, U, 4, quarters[0][i], quarters[1][i]), satWords32(T, U, 4, quarters[2][i], quarters[3][i]));
            storeBytes(dst, i * 16, @shuffle(u8, low, undefined, quadMask(16)));
        }
        return;
    }
    // SSE2 has no byte shuffle: build eight frames per channel pair and finish
    // the interleave with four unpack instructions.
    const quads = N / 4;
    inline for (0..(quads + 1) / 2) |i| {
        // N == 4 has a single lane pair, reused to fill the unused register half.
        const upper = if (comptime 2 * i + 1 < quads) 2 * i + 1 else 2 * i;
        var words: [4]I16x8 = undefined;
        inline for (0..4) |channel| words[channel] = satWords32(T, U, 4, quarters[channel][2 * i], quarters[channel][upper]);
        const groups = interleave4(Bytes16, satBytes(U, 8, words[0], words[2]), satBytes(U, 8, words[1], words[3]));
        storeBytes(dst, i * 32, groups[0]);
        if (comptime 2 * i + 1 < quads) storeBytes(dst, i * 32 + 16, groups[1]);
    }
}

/// `[ch0, ch2]` and `[ch1, ch3]` byte pairs become four-frame groups: the byte
/// unpack interleaves adjacent channels and the word unpack interleaves the two
/// channel pairs. Both stay inside each 128-bit lane, so `Bytes32` groups hold
/// frames 0..3 and 8..11 in the low lanes and 4..7 and 12..15 in the high ones.
inline fn interleave4(comptime V: type, b02: V, b13: V) [2]V {
    const low = unpackBytes(V, false, b02, b13);
    const high = unpackBytes(V, true, b02, b13);
    return .{ unpackWords(V, false, low, high), unpackWords(V, true, low, high) };
}

// ------------------------------------------------------------ 16-bit to 8-bit

/// Saturating 16-bit -> 16-bit stage whose result is exact after `PACK*WB`.
inline fn satWords16(comptime T: type, comptime U: type, comptime n: usize, value: @Vector(n, T)) @Vector(n, i16) {
    if (comptime T == i16) return value;
    return clampUnsignedU16(n * 2, if (U == u8) 0x01ff else 0x7fff, value);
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

// -------------------------------------------------- two-channel specializations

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
        if (comptime has_ssse3) {
            storeBytes(dst, i * 16, @shuffle(u8, bytes, undefined, pairByteMask(16)));
        } else {
            // PSHUFD $0x4e plus PUNPCKLBW interleaves both 64-bit halves.
            storeBytes(dst, i * 16, unpackBytes(Bytes16, false, bytes, swapHalvesOf(bytes)));
        }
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
        if (comptime has_ssse3) {
            storeBytes(dst, i * 16, @shuffle(u8, words, undefined, pairWordMask(16)));
        } else {
            storeBytes(dst, i * 16, unpackWords(Bytes16, false, words, swapHalvesOf(words)));
        }
    }
}

// ------------------------------------------------------------ 24-bit packing

/// Writes the low three bytes of four little-endian words.
inline fn storeU24Le4(dst: [*]u8, words: @Vector(4, u32)) void {
    const packed_bytes = @shuffle(u8, @as(Bytes16, @bitCast(words)), undefined, maskOf(16, .{ 0, 1, 2, 4, 5, 6, 8, 9, 10, 12, 13, 14, undefined, undefined, undefined, undefined }));
    @as(*align(1) u64, @ptrCast(dst)).* = @as(Words2, @bitCast(packed_bytes))[0];
    @as(*align(1) u32, @ptrCast(dst + 8)).* = @as(@Vector(4, u32), @bitCast(packed_bytes))[2];
}

/// Writes the low three bytes of eight little-endian words.
inline fn storeU24Le8(dst: [*]u8, words: @Vector(8, u32)) void {
    // The high lane ends with the four bytes that complete the 16-byte store;
    // its first eight bytes form the remaining store.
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

/// GPR packing for profiles without a byte shuffle: each 64-bit half yields six
/// packed bytes, so one 8-byte and one 4-byte store finish four words.
inline fn storeU24Gpr(dst: [*]u8, words: @Vector(4, u32)) void {
    const q01: u64 = @bitCast(@shuffle(u32, words, undefined, [2]i32{ 0, 1 }));
    const q23: u64 = @bitCast(@shuffle(u32, words, undefined, [2]i32{ 2, 3 }));
    const p01 = (q01 & 0x00ff_ffff) | ((q01 >> 8) & 0x00ff_ffff_000000);
    const p23 = (q23 & 0x00ff_ffff) | ((q23 >> 8) & 0x00ff_ffff_000000);
    @as(*align(1) u64, @ptrCast(dst)).* = p01 | (p23 << 48);
    @as(*align(1) u32, @ptrCast(dst + 8)).* = @truncate(p23 >> 16);
}

/// Writes the low three bytes of two little-endian words as one 6-byte run.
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
        inline for (0..N / 4) |i| storeU24Gpr(dst + i * 12, chunks[i]);
        return;
    }
    if (comptime N == 2) return storeU24Le2(dst, words);
    storeU24Le1(dst, words);
}

// ------------------------------------------------------------------- dispatch

pub fn narrowSupported(comptime T: type, comptime U: type, comptime N: usize, comptime channels: usize) bool {
    if (!has_sse2) return false;
    if (@typeInfo(T) != .int or @typeInfo(U) != .int) return false;
    const source_bits = @bitSizeOf(T);
    const target_bits = @bitSizeOf(U);
    if (target_bits >= source_bits) return false;
    if (channels == 4 and source_bits == 32 and target_bits == 8) return N >= 4;
    if (channels == 4 and source_bits == 16 and target_bits == 8) return N >= 8;
    // The two-channel paths pack both channels into one register and then
    // interleave with one byte shuffle. Without SSSE3 that shuffle becomes a
    // half swap plus two word unpacks, which measured 10-18% slower than the
    // portable per-channel narrowing, so the plain profile keeps the fallback.
    if (channels == 2 and source_bits == 16 and target_bits == 8) return N >= 8 and has_ssse3;
    // PACKUSDW is the only exact `u32`/`i32` -> `u16` saturation; without
    // SSE4.1 only the signed target keeps an exact SSE2 sequence.
    if (channels == 2 and source_bits == 32 and target_bits == 16) return N >= 4 and has_ssse3 and (has_sse41 or U == i16);
    return false;
}

pub fn storeNarrowSat(comptime T: type, comptime U: type, comptime N: usize, comptime channels: usize, dst: [*]U, values: [channels]@Vector(N, T)) void {
    const bytes: [*]u8 = @ptrCast(dst);
    if (comptime channels == 4 and @bitSizeOf(T) == 32) {
        store4x32To8(T, U, N, bytes, values);
    } else if (comptime channels == 4) {
        store4x16To8(T, U, N, bytes, values);
    } else if (comptime channels == 2 and @bitSizeOf(T) == 16) {
        store2x16To8(T, U, N, bytes, values);
    } else {
        store2x32To16(T, U, N, bytes, values);
    }
}
