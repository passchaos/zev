//! AArch64 NEON saturating integer narrowing (SQXTN / UQXTN / SQXTUN).
const std = @import("std");
const builtin = @import("builtin");

const is_aarch64 = builtin.cpu.arch == .aarch64 and builtin.zig_backend == .stage2_llvm;
pub const has_neon = is_aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);

inline fn sqxtnI8(v: @Vector(8, i16)) @Vector(8, i8) {
    return @extern(*const fn (@Vector(8, i16)) callconv(.c) @Vector(8, i8), .{ .name = "llvm.aarch64.neon.sqxtn.v8i8" })(v);
}
inline fn uqxtnU8(v: @Vector(8, u16)) @Vector(8, u8) {
    return @extern(*const fn (@Vector(8, u16)) callconv(.c) @Vector(8, u8), .{ .name = "llvm.aarch64.neon.uqxtn.v8i8" })(v);
}
inline fn sqxtunU8(v: @Vector(8, i16)) @Vector(8, u8) {
    return @extern(*const fn (@Vector(8, i16)) callconv(.c) @Vector(8, u8), .{ .name = "llvm.aarch64.neon.sqxtun.v8i8" })(v);
}

inline fn sqxtnI16(v: @Vector(4, i32)) @Vector(4, i16) {
    return @extern(*const fn (@Vector(4, i32)) callconv(.c) @Vector(4, i16), .{ .name = "llvm.aarch64.neon.sqxtn.v4i16" })(v);
}
inline fn uqxtnU16(v: @Vector(4, u32)) @Vector(4, u16) {
    return @extern(*const fn (@Vector(4, u32)) callconv(.c) @Vector(4, u16), .{ .name = "llvm.aarch64.neon.uqxtn.v4i16" })(v);
}
inline fn sqxtunU16(v: @Vector(4, i32)) @Vector(4, u16) {
    return @extern(*const fn (@Vector(4, i32)) callconv(.c) @Vector(4, u16), .{ .name = "llvm.aarch64.neon.sqxtun.v4i16" })(v);
}

inline fn sqxtnI32(v: @Vector(2, i64)) @Vector(2, i32) {
    return @extern(*const fn (@Vector(2, i64)) callconv(.c) @Vector(2, i32), .{ .name = "llvm.aarch64.neon.sqxtn.v2i32" })(v);
}
inline fn uqxtnU32(v: @Vector(2, u64)) @Vector(2, u32) {
    return @extern(*const fn (@Vector(2, u64)) callconv(.c) @Vector(2, u32), .{ .name = "llvm.aarch64.neon.uqxtn.v2i32" })(v);
}
inline fn sqxtunU32(v: @Vector(2, i64)) @Vector(2, u32) {
    return @extern(*const fn (@Vector(2, i64)) callconv(.c) @Vector(2, u32), .{ .name = "llvm.aarch64.neon.sqxtun.v2i32" })(v);
}

inline fn padMask(comptime dst_n: usize, comptime src_n: usize) [dst_n]i32 {
    var m: [dst_n]i32 = undefined;
    for (&m, 0..) |*slot, i| slot.* = @intCast(i % src_n);
    return m;
}

inline fn iotaMask(comptime W: usize) [W]i32 {
    var m: [W]i32 = undefined;
    for (&m, 0..) |*slot, i| slot.* = @intCast(i);
    return m;
}

// Single-step half-width saturating narrow on one 128-bit input chunk (16 / @sizeOf(T) lanes).
inline fn narrowHalfChunk(comptime T: type, comptime H: type, v: @Vector(16 / @sizeOf(T), T)) @Vector(16 / @sizeOf(T), H) {
    const W = 16 / @sizeOf(T);
    const t_signed = @typeInfo(T).int.signedness == .signed;
    const h_signed = @typeInfo(H).int.signedness == .signed;
    if (comptime t_signed and h_signed) {
        return switch (T) {
            i16 => sqxtnI8(v),
            i32 => sqxtnI16(v),
            i64 => sqxtnI32(v),
            else => unreachable,
        };
    }
    if (comptime t_signed and !h_signed) {
        return switch (T) {
            i16 => sqxtunU8(v),
            i32 => sqxtunU16(v),
            i64 => sqxtunU32(v),
            else => unreachable,
        };
    }
    if (comptime !t_signed and !h_signed) {
        return switch (T) {
            u16 => uqxtnU8(v),
            u32 => uqxtnU16(v),
            u64 => uqxtnU32(v),
            else => unreachable,
        };
    }
    // Unsigned T -> Signed H: uqxtn to unsigned half, then clamp to maxInt(H).
    const UH = @Int(.unsigned, @bitSizeOf(H));
    const u_narrow: @Vector(W, UH) = switch (T) {
        u16 => uqxtnU8(v),
        u32 => uqxtnU16(v),
        u64 => uqxtnU32(v),
        else => unreachable,
    };
    const clamped: @Vector(W, UH) = @min(u_narrow, @as(@Vector(W, UH), @splat(std.math.maxInt(H))));
    return @bitCast(clamped);
}

inline fn narrowStep(comptime T: type, comptime H: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, H) {
    const chunk_lanes = 16 / @sizeOf(T);
    if (comptime N < chunk_lanes) {
        const padded = @shuffle(T, value, undefined, padMask(chunk_lanes, N));
        const narrowed = narrowHalfChunk(T, H, padded);
        return @shuffle(H, narrowed, undefined, iotaMask(N));
    }
    if (comptime N == chunk_lanes) {
        return narrowHalfChunk(T, H, value);
    }
    if (comptime N * @sizeOf(T) >= 32) {
        return narrowLarge(T, H, N, value);
    }
    const num_chunks = N / chunk_lanes;
    const chunks: [num_chunks]@Vector(chunk_lanes, T) = @bitCast(value);
    var out: [num_chunks]@Vector(chunk_lanes, H) = undefined;
    inline for (0..num_chunks) |i| {
        out[i] = narrowHalfChunk(T, H, chunks[i]);
    }
    return @bitCast(out);
}

noinline fn narrowLarge(comptime T: type, comptime H: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, H) {
    const chunk_lanes = 16 / @sizeOf(T);
    const num_chunks = N / chunk_lanes;
    const chunks: [num_chunks]@Vector(chunk_lanes, T) = @bitCast(value);
    var out: [num_chunks]@Vector(chunk_lanes, H) = undefined;
    inline for (0..num_chunks) |i| {
        out[i] = narrowHalfChunk(T, H, chunks[i]);
    }
    return @bitCast(out);
}

pub fn supportsNarrowSat(comptime T: type, comptime U: type, comptime N: usize) bool {
    _ = U;
    if (!has_neon or N < 2) return false;
    return T == u64 or T == i64 or T == u32 or T == i32 or T == u16 or T == i16;
}

pub inline fn narrowSat(comptime T: type, comptime U: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, U) {
    const t_bits = @bitSizeOf(T);
    const u_bits = @bitSizeOf(U);
    if (comptime t_bits == 2 * u_bits) {
        return narrowStep(T, U, N, value);
    }
    const t_signed = @typeInfo(T).int.signedness == .signed;
    if (comptime t_bits == 32 and u_bits == 8) {
        const Mid = if (t_signed) i16 else u16;
        return narrowStep(Mid, U, N, narrowStep(T, Mid, N, value));
    }
    // 64 -> 16 or 64 -> 8
    const Mid32 = if (t_signed) i32 else u32;
    const v32 = narrowStep(T, Mid32, N, value);
    if (comptime u_bits == 16) {
        return narrowStep(Mid32, U, N, v32);
    }
    const Mid16 = if (t_signed) i16 else u16;
    return narrowStep(Mid16, U, N, narrowStep(Mid32, Mid16, N, v32));
}
