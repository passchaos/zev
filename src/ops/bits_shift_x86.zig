//! Uniform dynamic lane shifts (`shiftLeft`, `shiftRight`) and rotations
//! (`rotateLeft`, `rotateRight`) for SSE2 and AVX2 integer vectors.
const std = @import("std");
const builtin = @import("builtin");

pub const has_sse2 = builtin.zig_backend == .stage2_llvm and builtin.cpu.arch == .x86_64 and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
pub const has_avx2 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

pub fn supportsShift(comptime T: type, comptime N: usize) bool {
    return has_sse2 and N * @sizeOf(T) >= 16;
}

const shl8_masks: [8]u8 = .{ 0xFF, 0xFE, 0xFC, 0xF8, 0xF0, 0xE0, 0xC0, 0x80 };
const shr8_masks: [8]u8 = .{ 0xFF, 0x7F, 0x3F, 0x1F, 0x0F, 0x07, 0x03, 0x01 };
const sign8_masks: [8]u8 = .{ 0x80, 0x40, 0x20, 0x10, 0x08, 0x04, 0x02, 0x01 };

const shl8_masks16: [8]@Vector(16, u8) align(16) = makeByteMaskTable16(shl8_masks);
const shr8_masks16: [8]@Vector(16, u8) align(16) = makeByteMaskTable16(shr8_masks);
const sign8_masks16: [8]@Vector(16, u8) align(16) = makeByteMaskTable16(sign8_masks);

fn makeByteMaskTable16(comptime table: [8]u8) [8]@Vector(16, u8) {
    var result: [8]@Vector(16, u8) = undefined;
    for (&result, table) |*row, byte| row.* = @splat(byte);
    return result;
}

const MaskKind = enum { shl, shr, sign };

inline fn byteMaskChunk(comptime chunk_bytes: usize, comptime kind: MaskKind, count: u3) @Vector(chunk_bytes, u8) {
    if (comptime chunk_bytes == 16 and !has_avx2) {
        return switch (kind) {
            .shl => shl8_masks16[count],
            .shr => shr8_masks16[count],
            .sign => sign8_masks16[count],
        };
    }
    const byte = switch (kind) {
        .shl => shl8_masks[count],
        .shr => shr8_masks[count],
        .sign => sign8_masks[count],
    };
    return @splat(byte);
}

inline fn shiftCountVec(comptime Lane: type, count: u32) @Vector(16 / @sizeOf(Lane), Lane) {
    return @bitCast(@Vector(4, u32){ count, 0, 0, 0 });
}

inline fn psllChunk(comptime chunk_bytes: usize, comptime Lane: type, v: @Vector(chunk_bytes / @sizeOf(Lane), Lane), count: u32) @Vector(chunk_bytes / @sizeOf(Lane), Lane) {
    const V = @Vector(chunk_bytes / @sizeOf(Lane), Lane);
    const C = @Vector(16 / @sizeOf(Lane), Lane);
    const name = comptime switch (chunk_bytes) {
        32 => switch (Lane) {
            i16 => "llvm.x86.avx2.psll.w",
            i32 => "llvm.x86.avx2.psll.d",
            i64 => "llvm.x86.avx2.psll.q",
            else => unreachable,
        },
        16 => switch (Lane) {
            i16 => "llvm.x86.sse2.psll.w",
            i32 => "llvm.x86.sse2.psll.d",
            i64 => "llvm.x86.sse2.psll.q",
            else => unreachable,
        },
        else => unreachable,
    };
    return @extern(*const fn (V, C) callconv(.c) V, .{ .name = name })(v, shiftCountVec(Lane, count));
}

inline fn psrlChunk(comptime chunk_bytes: usize, comptime Lane: type, v: @Vector(chunk_bytes / @sizeOf(Lane), Lane), count: u32) @Vector(chunk_bytes / @sizeOf(Lane), Lane) {
    const V = @Vector(chunk_bytes / @sizeOf(Lane), Lane);
    const C = @Vector(16 / @sizeOf(Lane), Lane);
    const name = comptime switch (chunk_bytes) {
        32 => switch (Lane) {
            i16 => "llvm.x86.avx2.psrl.w",
            i32 => "llvm.x86.avx2.psrl.d",
            i64 => "llvm.x86.avx2.psrl.q",
            else => unreachable,
        },
        16 => switch (Lane) {
            i16 => "llvm.x86.sse2.psrl.w",
            i32 => "llvm.x86.sse2.psrl.d",
            i64 => "llvm.x86.sse2.psrl.q",
            else => unreachable,
        },
        else => unreachable,
    };
    return @extern(*const fn (V, C) callconv(.c) V, .{ .name = name })(v, shiftCountVec(Lane, count));
}

inline fn psraChunk(comptime chunk_bytes: usize, comptime Lane: type, v: @Vector(chunk_bytes / @sizeOf(Lane), Lane), count: u32) @Vector(chunk_bytes / @sizeOf(Lane), Lane) {
    const V = @Vector(chunk_bytes / @sizeOf(Lane), Lane);
    const C = @Vector(16 / @sizeOf(Lane), Lane);
    const name = comptime switch (chunk_bytes) {
        32 => switch (Lane) {
            i16 => "llvm.x86.avx2.psra.w",
            i32 => "llvm.x86.avx2.psra.d",
            else => unreachable,
        },
        16 => switch (Lane) {
            i16 => "llvm.x86.sse2.psra.w",
            i32 => "llvm.x86.sse2.psra.d",
            else => unreachable,
        },
        else => unreachable,
    };
    return @extern(*const fn (V, C) callconv(.c) V, .{ .name = name })(v, shiftCountVec(Lane, count));
}

inline fn shiftLeftChunk(comptime T: type, comptime chunk_bytes: usize, chunk: @Vector(chunk_bytes / @sizeOf(T), T), count: std.math.Log2Int(T)) @Vector(chunk_bytes / @sizeOf(T), T) {
    const c: u32 = count;
    return switch (@bitSizeOf(T)) {
        8 => blk: {
            const shifted: @Vector(chunk_bytes, u8) = @bitCast(psllChunk(chunk_bytes, i16, @bitCast(chunk), c));
            break :blk @bitCast(shifted & byteMaskChunk(chunk_bytes, .shl, count));
        },
        16 => @bitCast(psllChunk(chunk_bytes, i16, @bitCast(chunk), c)),
        32 => @bitCast(psllChunk(chunk_bytes, i32, @bitCast(chunk), c)),
        64 => @bitCast(psllChunk(chunk_bytes, i64, @bitCast(chunk), c)),
        else => unreachable,
    };
}

inline fn shiftRightChunk(comptime T: type, comptime chunk_bytes: usize, chunk: @Vector(chunk_bytes / @sizeOf(T), T), count: std.math.Log2Int(T)) @Vector(chunk_bytes / @sizeOf(T), T) {
    const c: u32 = count;
    const is_signed = @typeInfo(T).int.signedness == .signed;
    return switch (@bitSizeOf(T)) {
        8 => blk: {
            const shifted: @Vector(chunk_bytes, u8) = @bitCast(psrlChunk(chunk_bytes, i16, @bitCast(chunk), c));
            const logical = shifted & byteMaskChunk(chunk_bytes, .shr, count);
            if (!is_signed) break :blk @bitCast(logical);
            const sign = byteMaskChunk(chunk_bytes, .sign, count);
            break :blk @bitCast((logical ^ sign) -% sign);
        },
        16 => @bitCast(if (is_signed) psraChunk(chunk_bytes, i16, @bitCast(chunk), c) else psrlChunk(chunk_bytes, i16, @bitCast(chunk), c)),
        32 => @bitCast(if (is_signed) psraChunk(chunk_bytes, i32, @bitCast(chunk), c) else psrlChunk(chunk_bytes, i32, @bitCast(chunk), c)),
        64 => blk: {
            const logical = psrlChunk(chunk_bytes, i64, @bitCast(chunk), c);
            if (!is_signed) break :blk @bitCast(logical);
            const sign_bit: @Vector(chunk_bytes / 8, i64) = @splat(std.math.minInt(i64));
            const sign = psrlChunk(chunk_bytes, i64, sign_bit, c);
            break :blk @bitCast((logical ^ sign) -% sign);
        },
        else => unreachable,
    };
}

inline fn rotateChunk(comptime left: bool, comptime T: type, comptime chunk_bytes: usize, chunk: @Vector(chunk_bytes / @sizeOf(T), T), count: std.math.Log2Int(T)) @Vector(chunk_bytes / @sizeOf(T), T) {
    const c: u32 = count;
    return switch (@bitSizeOf(T)) {
        8 => blk: {
            const inv: u32 = 8 - c;
            const l: @Vector(chunk_bytes, u8) = @bitCast(psllChunk(chunk_bytes, i16, @bitCast(chunk), if (left) c else inv));
            const r: @Vector(chunk_bytes, u8) = @bitCast(psrlChunk(chunk_bytes, i16, @bitCast(chunk), if (left) inv else c));
            if (left) {
                const mask = byteMaskChunk(chunk_bytes, .shl, count);
                break :blk @bitCast((l & mask) | (r & ~mask));
            } else {
                const mask = byteMaskChunk(chunk_bytes, .shr, count);
                break :blk @bitCast((r & mask) | (l & ~mask));
            }
        },
        16 => blk: {
            const inv: u32 = 16 - c;
            break :blk @bitCast(psllChunk(chunk_bytes, i16, @bitCast(chunk), if (left) c else inv) |
                psrlChunk(chunk_bytes, i16, @bitCast(chunk), if (left) inv else c));
        },
        // Passing wrapped (0 -% count) keeps the shift strictly < bitSizeOf(T)
        // (and for count == 0, (v << 0) | (v >> 0) == v) so AVX2 lowers both
        // shifts in loops to 1-uop vpsllvd/vpsrlvd and vpsllvq/vpsrlvq instead
        // of 2-uop XMM-count shifts.
        32 => blk: {
            const inv: u32 = 0 -% count;
            break :blk @bitCast(psllChunk(chunk_bytes, i32, @bitCast(chunk), if (left) c else inv) |
                psrlChunk(chunk_bytes, i32, @bitCast(chunk), if (left) inv else c));
        },
        64 => blk: {
            const inv: u32 = 0 -% count;
            break :blk @bitCast(psllChunk(chunk_bytes, i64, @bitCast(chunk), if (left) c else inv) |
                psrlChunk(chunk_bytes, i64, @bitCast(chunk), if (left) inv else c));
        },
        else => unreachable,
    };
}

pub inline fn shiftLeft(comptime T: type, comptime N: usize, value: @Vector(N, T), count: std.math.Log2Int(T)) @Vector(N, T) {
    const bytes = N * @sizeOf(T);
    const chunk_bytes: usize = if (comptime has_avx2 and bytes >= 32) 32 else 16;
    const lanes = chunk_bytes / @sizeOf(T);
    if (comptime N == lanes) return shiftLeftChunk(T, chunk_bytes, value, count);
    const Chunk = @Vector(lanes, T);
    const chunks: [N / lanes]Chunk = @bitCast(value);
    var out: [N / lanes]Chunk = undefined;
    inline for (0..N / lanes) |i| out[i] = shiftLeftChunk(T, chunk_bytes, chunks[i], count);
    return @bitCast(out);
}

pub inline fn shiftRight(comptime T: type, comptime N: usize, value: @Vector(N, T), count: std.math.Log2Int(T)) @Vector(N, T) {
    const bytes = N * @sizeOf(T);
    const chunk_bytes: usize = if (comptime has_avx2 and bytes >= 32) 32 else 16;
    const lanes = chunk_bytes / @sizeOf(T);
    if (comptime N == lanes) return shiftRightChunk(T, chunk_bytes, value, count);
    const Chunk = @Vector(lanes, T);
    const chunks: [N / lanes]Chunk = @bitCast(value);
    var out: [N / lanes]Chunk = undefined;
    inline for (0..N / lanes) |i| out[i] = shiftRightChunk(T, chunk_bytes, chunks[i], count);
    return @bitCast(out);
}

pub inline fn rotateLeft(comptime T: type, comptime N: usize, value: @Vector(N, T), count: std.math.Log2Int(T)) @Vector(N, T) {
    const bytes = N * @sizeOf(T);
    const chunk_bytes: usize = if (comptime has_avx2 and bytes >= 32) 32 else 16;
    const lanes = chunk_bytes / @sizeOf(T);
    if (comptime N == lanes) return rotateChunk(true, T, chunk_bytes, value, count);
    const Chunk = @Vector(lanes, T);
    const chunks: [N / lanes]Chunk = @bitCast(value);
    var out: [N / lanes]Chunk = undefined;
    inline for (0..N / lanes) |i| out[i] = rotateChunk(true, T, chunk_bytes, chunks[i], count);
    return @bitCast(out);
}

pub inline fn rotateRight(comptime T: type, comptime N: usize, value: @Vector(N, T), count: std.math.Log2Int(T)) @Vector(N, T) {
    const bytes = N * @sizeOf(T);
    const chunk_bytes: usize = if (comptime has_avx2 and bytes >= 32) 32 else 16;
    const lanes = chunk_bytes / @sizeOf(T);
    if (comptime N == lanes) return rotateChunk(false, T, chunk_bytes, value, count);
    const Chunk = @Vector(lanes, T);
    const chunks: [N / lanes]Chunk = @bitCast(value);
    var out: [N / lanes]Chunk = undefined;
    inline for (0..N / lanes) |i| out[i] = rotateChunk(false, T, chunk_bytes, chunks[i], count);
    return @bitCast(out);
}
