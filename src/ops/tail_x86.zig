const std = @import("std");
const builtin = @import("builtin");
const avx2 = @import("../intrinsics/x86_avx2.zig");

const is_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const has_sse2 = is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
const has_ssse3 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3);
const has_avx2 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

const Bytes16 = @Vector(16, u8);
const Bytes32 = @Vector(32, u8);
const Dwords8 = @Vector(8, i32);

pub fn supported(comptime T: type, comptime N: usize) bool {
    const vec_bytes = N * @sizeOf(T);
    return has_sse2 and N >= 2 and vec_bytes <= 64;
}

pub fn supportsActive(comptime N: usize) bool {
    return has_sse2 and N >= 2 and N <= 32;
}

// Single 64-byte cache line: prefix_masks[32 - k ..][0..N] holds k bytes of
// 0xFF followed by N - k bytes of 0x00 for any 0 <= k <= N <= 32.
const prefix_masks: [64]u8 align(64) = ([_]u8{0xff} ** 32) ++ ([_]u8{0x00} ** 32);

// Sliding 32-byte VPSHUFB control table for 16..31-byte overlapping loads:
// hi_slide[32 - byte_len ..][0..16] yields [16-s, ..., 15, 0x80, ..., 0x80]
// where s = byte_len - 16 in 0..15.
const hi_slide: [32]u8 align(32) = .{
    0,    1,    2,    3,    4,    5,    6,    7,
    8,    9,    10,   11,   12,   13,   14,   15,
    0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80,
    0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80,
};

// Merge [lo8 | hi8] into bytes 0..(8+s) with 0x80 fill markers in (8+s)..16.
const merge8_controls: [8]Bytes16 align(64) = blk: {
    var table: [8]Bytes16 = undefined;
    for (&table, 0..) |*row, s| {
        var bytes: [16]u8 = @splat(0x80);
        for (0..8) |i| bytes[i] = @intCast(i);
        for (0..s) |i| bytes[8 + i] = @intCast(16 - s + i);
        row.* = bytes;
    }
    break :blk table;
};

// Extract 8 contiguous bytes starting at offset s (0..7) from a 16-byte vector.
const tail8_controls: [8]Bytes16 align(64) = blk: {
    var table: [8]Bytes16 = undefined;
    for (&table, 0..) |*row, s| {
        var bytes: [16]u8 = @splat(0x80);
        for (0..8) |i| bytes[i] = @intCast(s + i);
        row.* = bytes;
    }
    break :blk table;
};

// Extract 16 contiguous bytes starting at offset s (0..15) from [lo16 | hi16]:
// lane 0 places lo16[s..16] at 0..(16-s); lane 1 places hi16[0..s] at (16-s)..16.
const align16_controls: [16]Bytes32 align(64) = blk: {
    var table: [16]Bytes32 = undefined;
    for (&table, 0..) |*row, s| {
        var bytes: [32]u8 = @splat(0x80);
        for (0..16 - s) |i| bytes[i] = @intCast(s + i);
        for (0..s) |i| bytes[16 + (16 - s) + i] = @intCast(i);
        row.* = bytes;
    }
    break :blk table;
};

// Extract 4 contiguous dwords starting at dword offset s (0..3) into low 128 bits.
const dword_tail4_controls: [4]Dwords8 align(64) = .{
    .{ 0, 1, 2, 3, 0, 0, 0, 0 },
    .{ 1, 2, 3, 4, 0, 0, 0, 0 },
    .{ 2, 3, 4, 5, 0, 0, 0, 0 },
    .{ 3, 4, 5, 6, 0, 0, 0, 0 },
};

inline fn readU16(p: [*]const u8) u16 {
    return @as(*align(1) const u16, @ptrCast(p)).*;
}
inline fn readU32(p: [*]const u8) u32 {
    return @as(*align(1) const u32, @ptrCast(p)).*;
}
inline fn readU64(p: [*]const u8) u64 {
    return @as(*align(1) const u64, @ptrCast(p)).*;
}
inline fn readB16(p: [*]const u8) Bytes16 {
    return @as(*align(1) const Bytes16, @ptrCast(p)).*;
}
inline fn writeU16(p: [*]u8, v: u16) void {
    @as(*align(1) u16, @ptrCast(p)).* = v;
}
inline fn writeU32(p: [*]u8, v: u32) void {
    @as(*align(1) u32, @ptrCast(p)).* = v;
}
inline fn writeU64(p: [*]u8, v: u64) void {
    @as(*align(1) u64, @ptrCast(p)).* = v;
}
inline fn writeB16(p: [*]u8, v: Bytes16) void {
    @as(*align(1) Bytes16, @ptrCast(p)).* = v;
}

/// Returns a byte-granular prefix mask (`0xff` for bytes `0..byte_len`, `0x00`
/// for `byte_len..vec_bytes`) for `0 <= byte_len <= vec_bytes <= 32`.
pub inline fn activeBytes(comptime vec_bytes: usize, byte_len: usize) @Vector(vec_bytes, u8) {
    comptime std.debug.assert(vec_bytes <= 32);
    const base: [*]const u8 = @as([*]const u8, &prefix_masks) + 32;
    return (base - byte_len)[0..vec_bytes].*;
}

pub inline fn active(comptime N: usize, len: usize) @Vector(N, bool) {
    const clamped: usize = @min(len, N);
    // Pointer subtraction avoids LLVM folding 32 - @min(u8, 32) into an 8-bit
    // saturating sub (movb $32, %bl; subb) which creates a partial-register stall.
    const raw: @Vector(N, i8) = @bitCast(activeBytes(N, clamped));
    return raw < @as(@Vector(N, i8), @splat(0));
}

// Read 1..3 bytes into a 4-byte vector, preserving exact fill bits in [byte_len..4).
inline fn loadOr4(p: [*]const u8, byte_len: usize, fill32: u32) u32 {
    if (byte_len >= 2) {
        const lo2: u32 = readU16(p);
        const hi2: u32 = readU16(p + (byte_len - 2));
        const word: u32 = lo2 | (hi2 << @as(u5, @intCast((byte_len - 2) * 8)));
        const fill_mask: u32 = @as(u32, 0xffff_ffff) << @as(u5, @intCast(byte_len * 8));
        return word | (fill32 & fill_mask);
    }
    return @as(u32, p[0]) | (fill32 & 0xffff_ff00);
}

// Read 1..7 bytes into an 8-byte vector, preserving exact fill bits in [byte_len..8).
inline fn loadOr8(comptime elem_size: usize, p: [*]const u8, byte_len: usize, fill64: u64) u64 {
    if (byte_len >= 4) {
        const lo4: u64 = readU32(p);
        const hi4: u64 = readU32(p + (byte_len - 4));
        const word: u64 = lo4 | (hi4 << @as(u6, @intCast((byte_len - 4) * 8)));
        const fill_mask: u64 = @as(u64, 0xffff_ffff_ffff_ffff) << @as(u6, @intCast(byte_len * 8));
        return word | (fill64 & fill_mask);
    }
    if (comptime elem_size == 2) {
        return @as(u64, readU16(p)) | (fill64 & 0xffff_ffff_ffff_0000);
    }
    const lo32 = loadOr4(p, byte_len, @truncate(fill64));
    return @as(u64, lo32) | (fill64 & 0xffff_ffff_0000_0000);
}

// Read 1..3 32-bit lanes into a 16-byte vector with exact fill bits.
inline fn loadOrDword4(p: [*]const u8, len: usize, fill16: Bytes16) Bytes16 {
    var res: @Vector(4, u32) = @bitCast(fill16);
    if (len >= 2) {
        var q: @Vector(2, u64) = @bitCast(res);
        q[0] = readU64(p);
        res = @bitCast(q);
        if (len == 3) res[2] = readU32(p + 8);
        return @bitCast(res);
    }
    res[0] = readU32(p);
    return @bitCast(res);
}

// Read 1..15 bytes into a 16-byte vector, touching strictly p[0..byte_len].
inline fn loadOr16(comptime elem_size: usize, p: [*]const u8, byte_len: usize, fill16: Bytes16) Bytes16 {
    if (comptime elem_size == 4) {
        return loadOrDword4(p, byte_len >> 2, fill16);
    }
    const fill64: u64 = @as(@Vector(2, u64), @bitCast(fill16))[0];
    if (byte_len >= 8) {
        const lo8 = readU64(p);
        const hi8 = readU64(p + (byte_len - 8));
        if (comptime has_ssse3) {
            const pair: Bytes16 = @bitCast(@Vector(2, u64){ lo8, hi8 });
            // Because 8 and byte_len are multiples of elem_size, every source byte
            // copied by VPSHUFB has the same phase mod elem_size as its destination,
            // so XORing with fill16 before and after preserves arbitrary multi-byte fill.
            return avx2.shuffleBytes128(pair ^ fill16, merge8_controls[byte_len - 8]) ^ fill16;
        }
        const s = byte_len - 8;
        const mask: u64 = (@as(u64, 1) << @as(u6, @intCast(s * 8))) - 1;
        const shift: u6 = @intCast(((8 - s) & 7) * 8);
        const hi_word: u64 = ((hi8 >> shift) & mask) | (fill64 & ~mask);
        return @bitCast(@Vector(2, u64){ lo8, hi_word });
    }
    if (byte_len >= 4) {
        const lo_word = loadOr8(elem_size, p, byte_len, fill64);
        return @bitCast(@Vector(2, u64){ lo_word, fill64 });
    }
    if (comptime elem_size == 2) {
        var res: @Vector(8, u16) = @bitCast(fill16);
        res[0] = readU16(p);
        return @bitCast(res);
    }
    if (byte_len >= 2) {
        var res: @Vector(4, u32) = @bitCast(fill16);
        res[0] = loadOr4(p, byte_len, res[0]);
        return @bitCast(res);
    }
    var res = fill16;
    res[0] = p[0];
    return res;
}

// Read 1..31 bytes into a 32-byte vector, touching strictly p[0..byte_len].
inline fn loadOr32(comptime T: type, p: [*]const u8, len: usize, fill: T) @Vector(32 / @sizeOf(T), T) {
    const N = 32 / @sizeOf(T);
    const elem_size = @sizeOf(T);
    if (comptime elem_size == 8) {
        const fill16: @Vector(2, u64) = @bitCast(@as(@Vector(2, T), @splat(fill)));
        if (len >= 2) {
            const lo16: @Vector(2, u64) = @bitCast(readB16(p));
            var hi16 = fill16;
            if (len == 3) hi16[0] = readU64(p + 16);
            return @bitCast(std.simd.join(lo16, hi16));
        }
        var lo16 = fill16;
        lo16[0] = readU64(p);
        return @bitCast(std.simd.join(lo16, fill16));
    }
    const fill_vec: Bytes32 = @bitCast(@as(@Vector(N, T), @splat(fill)));
    const fill16 = std.simd.extract(fill_vec, 0, 16);
    const byte_len = len * elem_size;
    if (byte_len >= 16) {
        const lo16 = readB16(p);
        if (comptime has_ssse3) {
            const hi_raw = readB16(p + (byte_len - 16));
            const ctrl = readB16(@as([*]const u8, &hi_slide) + (32 - byte_len));
            const hi16 = avx2.shuffleBytes128(hi_raw ^ fill16, ctrl) ^ fill16;
            return @bitCast(std.simd.join(lo16, hi16));
        }
        const rem = byte_len - 16;
        const hi16 = if (rem == 0) fill16 else loadOr16(elem_size, p + 16, rem, fill16);
        return @bitCast(std.simd.join(lo16, hi16));
    }
    const lo16 = loadOr16(elem_size, p, byte_len, fill16);
    return @bitCast(std.simd.join(lo16, fill16));
}

/// Reads strictly `slice.len` elements (`0 < slice.len < N`) with zero stack
/// spill, zero memcpy call, and zero over-read across any byte boundary.
pub inline fn loadOr(comptime T: type, comptime N: usize, slice: []const T, fill: T) @Vector(N, T) {
    const vec_bytes = N * @sizeOf(T);
    const p: [*]const u8 = @ptrCast(slice.ptr);
    if (comptime N == 2) {
        return .{ slice[0], fill };
    }
    if (comptime vec_bytes == 4) {
        const fill32: u32 = @bitCast(@as(@Vector(N, T), @splat(fill)));
        return @bitCast(loadOr4(p, slice.len * @sizeOf(T), fill32));
    }
    if (comptime vec_bytes == 8) {
        const fill64: u64 = @bitCast(@as(@Vector(N, T), @splat(fill)));
        return @bitCast(loadOr8(@sizeOf(T), p, slice.len * @sizeOf(T), fill64));
    }
    if (comptime vec_bytes == 16) {
        const fill16: Bytes16 = @bitCast(@as(@Vector(N, T), @splat(fill)));
        return @bitCast(loadOr16(@sizeOf(T), p, slice.len * @sizeOf(T), fill16));
    }
    if (comptime vec_bytes == 32) {
        return loadOr32(T, p, slice.len, fill);
    }
    // vec_bytes == 64: split into two exact 32-byte halves.
    const half = N / 2;
    const fill_half: @Vector(half, T) = @splat(fill);
    if (slice.len >= half) {
        const lo: @Vector(half, T) = slice.ptr[0..half].*;
        const rem = slice.len - half;
        const hi = if (rem == 0) fill_half else loadOr32(T, p + 32, rem, fill);
        return std.simd.join(lo, hi);
    }
    const lo = loadOr32(T, p, slice.len, fill);
    return std.simd.join(lo, fill_half);
}

// Write 1..3 bytes strictly within p[0..byte_len].
inline fn store4(p: [*]u8, byte_len: usize, lo32: u32) void {
    if (byte_len >= 2) {
        writeU16(p, @truncate(lo32));
        writeU16(p + (byte_len - 2), @truncate(lo32 >> @as(u5, @intCast((byte_len - 2) * 8))));
        return;
    }
    p[0] = @truncate(lo32);
}

// Write 1..7 bytes strictly within p[0..byte_len].
inline fn store8(comptime elem_size: usize, p: [*]u8, byte_len: usize, lo64: u64) void {
    if (byte_len >= 4) {
        writeU32(p, @truncate(lo64));
        writeU32(p + (byte_len - 4), @truncate(lo64 >> @as(u6, @intCast((byte_len - 4) * 8))));
        return;
    }
    if (comptime elem_size == 2) {
        writeU16(p, @truncate(lo64));
        return;
    }
    store4(p, byte_len, @truncate(lo64));
}

// Write 1..3 32-bit lanes strictly within p[0..len*4].
inline fn storeDword4(p: [*]u8, len: usize, raw16: Bytes16) void {
    if (len >= 2) {
        writeU64(p, @as(@Vector(2, u64), @bitCast(raw16))[0]);
        if (len == 3) writeU32(p + 8, @as(@Vector(4, u32), @bitCast(raw16))[2]);
        return;
    }
    writeU32(p, @as(@Vector(4, u32), @bitCast(raw16))[0]);
}

// Write 1..15 bytes strictly within p[0..byte_len].
inline fn store16(comptime elem_size: usize, p: [*]u8, byte_len: usize, raw16: Bytes16) void {
    if (comptime elem_size == 4) {
        storeDword4(p, byte_len >> 2, raw16);
        return;
    }
    if (byte_len >= 8) {
        const s = byte_len - 8;
        const u64s: @Vector(2, u64) = @bitCast(raw16);
        writeU64(p, u64s[0]);
        if (comptime has_ssse3) {
            const tail = avx2.shuffleBytes128(raw16, tail8_controls[s]);
            writeU64(p + s, @as(@Vector(2, u64), @bitCast(tail))[0]);
        } else {
            const shift: u6 = @intCast(s * 8);
            const wide: u128 = @bitCast(raw16);
            writeU64(p + s, @truncate(wide >> @as(u7, shift)));
        }
        return;
    }
    if (byte_len >= 4) {
        store8(elem_size, p, byte_len, @as(@Vector(2, u64), @bitCast(raw16))[0]);
        return;
    }
    if (comptime elem_size == 2) {
        writeU16(p, @as(@Vector(8, u16), @bitCast(raw16))[0]);
        return;
    }
    if (byte_len >= 2) {
        store4(p, byte_len, @as(@Vector(4, u32), @bitCast(raw16))[0]);
        return;
    }
    p[0] = raw16[0];
}

// Write 1..31 bytes strictly within p[0..byte_len].
inline fn store32(comptime T: type, p: [*]u8, len: usize, value: @Vector(32 / @sizeOf(T), T)) void {
    const elem_size = @sizeOf(T);
    const raw32: Bytes32 = @bitCast(value);
    const lo16 = std.simd.extract(raw32, 0, 16);
    if (comptime elem_size == 8) {
        if (len >= 2) {
            writeB16(p, lo16);
            if (len == 3) {
                const hi16: @Vector(2, u64) = @bitCast(std.simd.extract(raw32, 16, 16));
                writeU64(p + 16, hi16[0]);
            }
        } else {
            writeU64(p, @as(@Vector(2, u64), @bitCast(lo16))[0]);
        }
        return;
    }
    const byte_len = len * elem_size;
    if (byte_len >= 16) {
        writeB16(p, lo16);
        if (comptime elem_size == 4 and has_avx2) {
            const permuted = avx2.permuteDwords(@bitCast(raw32), dword_tail4_controls[len - 4]);
            writeB16(p + (byte_len - 16), std.simd.extract(@as(Bytes32, @bitCast(permuted)), 0, 16));
            return;
        }
        if (comptime has_avx2) {
            const aligned = avx2.shuffleBytes(raw32, align16_controls[byte_len - 16]);
            const tail16 = std.simd.extract(aligned, 0, 16) | std.simd.extract(aligned, 16, 16);
            writeB16(p + (byte_len - 16), tail16);
            return;
        }
        const rem = byte_len - 16;
        if (rem != 0) store16(elem_size, p + 16, rem, std.simd.extract(raw32, 16, 16));
        return;
    }
    store16(elem_size, p, byte_len, lo16);
}

/// Writes strictly `slice.len` elements (`0 < slice.len < N`) with zero stack
/// spill, zero memcpy call, and zero writes outside `[slice.ptr, slice.ptr + slice.len)`.
pub inline fn store(comptime T: type, comptime N: usize, slice: []T, value: @Vector(N, T)) void {
    const vec_bytes = N * @sizeOf(T);
    const p: [*]u8 = @ptrCast(slice.ptr);
    if (comptime N == 2) {
        slice[0] = value[0];
        return;
    }
    if (comptime vec_bytes == 4) {
        store4(p, slice.len * @sizeOf(T), @bitCast(value));
        return;
    }
    if (comptime vec_bytes == 8) {
        store8(@sizeOf(T), p, slice.len * @sizeOf(T), @bitCast(value));
        return;
    }
    if (comptime vec_bytes == 16) {
        store16(@sizeOf(T), p, slice.len * @sizeOf(T), @bitCast(value));
        return;
    }
    if (comptime vec_bytes == 32) {
        store32(T, p, slice.len, value);
        return;
    }
    // vec_bytes == 64: split into two exact 32-byte halves.
    const half = N / 2;
    const lo = std.simd.extract(value, 0, half);
    if (slice.len >= half) {
        slice.ptr[0..half].* = lo;
        const rem = slice.len - half;
        if (rem != 0) store32(T, p + 32, rem, std.simd.extract(value, half, half));
        return;
    }
    store32(T, p, slice.len, lo);
}

/// Reads strictly `byte_len` bytes (`0 < byte_len < vec_bytes`, multiple of
/// `step_bytes`) from a byte-aligned pointer into a zero-padded vector.
pub inline fn loadZeroBytes(
    comptime vec_bytes: usize,
    comptime step_bytes: usize,
    p: [*]const u8,
    byte_len: usize,
) @Vector(vec_bytes, u8) {
    if (comptime vec_bytes == 16) {
        if (comptime step_bytes == 8) {
            return @bitCast(@Vector(2, u64){ readU64(p), 0 });
        }
        return loadOr16(step_bytes, p, byte_len, @splat(0));
    }
    comptime std.debug.assert(vec_bytes == 32);
    if (comptime step_bytes == 16) {
        return std.simd.join(readB16(p), @as(Bytes16, @splat(0)));
    }
    const Gran = @Int(.unsigned, step_bytes * 8);
    return @bitCast(loadOr32(Gran, p, byte_len >> comptime std.math.log2_int(usize, step_bytes), 0));
}

/// Writes strictly `byte_len` bytes (`0 < byte_len < vec_bytes`, multiple of
/// `step_bytes`) from `raw` to a byte-aligned pointer.
pub inline fn storeBytes(
    comptime vec_bytes: usize,
    comptime step_bytes: usize,
    p: [*]u8,
    byte_len: usize,
    raw: @Vector(vec_bytes, u8),
) void {
    if (comptime vec_bytes == 16) {
        if (comptime step_bytes == 8) {
            writeU64(p, @as(@Vector(2, u64), @bitCast(raw))[0]);
            return;
        }
        store16(step_bytes, p, byte_len, raw);
        return;
    }
    comptime std.debug.assert(vec_bytes == 32);
    if (comptime step_bytes == 16) {
        writeB16(p, std.simd.extract(raw, 0, 16));
        return;
    }
    const Gran = @Int(.unsigned, step_bytes * 8);
    store32(Gran, p, byte_len >> comptime std.math.log2_int(usize, step_bytes), @bitCast(raw));
}
