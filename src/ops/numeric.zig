const std = @import("std");
const builtin = @import("builtin");
const blocks = @import("../block.zig");
const convert_x86 = @import("convert_x86.zig");
const numeric_x86 = @import("numeric_x86.zig");
const narrow_aarch64 = @import("narrow_sat_aarch64.zig");

const has_neon = narrow_aarch64.has_neon;

inline fn roundEvenChunkNeon(comptime T: type, v: @Vector(16 / @sizeOf(T), T)) @Vector(16 / @sizeOf(T), T) {
    @setFloatMode(.strict);
    const V = @Vector(16 / @sizeOf(T), T);
    const name = if (T == f32) "llvm.roundeven.v4f32" else "llvm.roundeven.v2f64";
    const r = @extern(*const fn (V) callconv(.c) V, .{ .name = name })(v);
    // Preserve exact sNaN/qNaN payload bits without quietening.
    return @select(T, v == v, r, v);
}

inline fn roundTiesEvenNeon(comptime T: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, T) {
    @setFloatMode(.strict);
    const lanes = 16 / @sizeOf(T);
    if (comptime N < lanes) {
        const pad_mask = comptime blk: {
            var m: [lanes]i32 = undefined;
            for (&m, 0..) |*slot, i| slot.* = if (i < N) @intCast(i) else -1;
            break :blk m;
        };
        const cut_mask = comptime blk: {
            var m: [N]i32 = undefined;
            for (&m, 0..) |*slot, i| slot.* = @intCast(i);
            break :blk m;
        };
        const padded = @shuffle(T, value, @as(@Vector(lanes, T), @splat(0)), pad_mask);
        return @shuffle(T, roundEvenChunkNeon(T, padded), undefined, cut_mask);
    }
    if (comptime N == lanes) return roundEvenChunkNeon(T, value);
    const chunks: [N / lanes]@Vector(lanes, T) = @bitCast(value);
    var out: [N / lanes]@Vector(lanes, T) = undefined;
    inline for (0..N / lanes) |i| out[i] = roundEvenChunkNeon(T, chunks[i]);
    return @bitCast(out);
}

inline fn fcvtSameWidthChunkNeon(comptime T: type, comptime I: type, v: @Vector(16 / @sizeOf(T), T)) @Vector(16 / @sizeOf(T), I) {
    const W = 16 / @sizeOf(T);
    const In = @Vector(W, T);
    const Out = @Vector(W, I);
    const name = switch (T) {
        f32 => if (I == i32) "llvm.aarch64.neon.fcvtzs.v4i32.v4f32" else "llvm.aarch64.neon.fcvtzu.v4i32.v4f32",
        f64 => if (I == i64) "llvm.aarch64.neon.fcvtzs.v2i64.v2f64" else "llvm.aarch64.neon.fcvtzu.v2i64.v2f64",
        else => unreachable,
    };
    return @extern(*const fn (In) callconv(.c) Out, .{ .name = name })(v);
}

inline fn fcvtSameWidthNeon(comptime T: type, comptime I: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, I) {
    const lanes = 16 / @sizeOf(T);
    if (comptime N < lanes) {
        const pad_mask = comptime blk: {
            var m: [lanes]i32 = undefined;
            for (&m, 0..) |*slot, i| slot.* = if (i < N) @intCast(i) else -1;
            break :blk m;
        };
        const cut_mask = comptime blk: {
            var m: [N]i32 = undefined;
            for (&m, 0..) |*slot, i| slot.* = @intCast(i);
            break :blk m;
        };
        const padded = @shuffle(T, value, @as(@Vector(lanes, T), @splat(0)), pad_mask);
        return @shuffle(I, fcvtSameWidthChunkNeon(T, I, padded), undefined, cut_mask);
    }
    if (comptime N == lanes) return fcvtSameWidthChunkNeon(T, I, value);
    const chunks: [N / lanes]@Vector(lanes, T) = @bitCast(value);
    var out: [N / lanes]@Vector(lanes, I) = undefined;
    inline for (0..N / lanes) |i| out[i] = fcvtSameWidthChunkNeon(T, I, chunks[i]);
    return @bitCast(out);
}

inline fn floatToIntSatNeon(comptime T: type, comptime U: type, comptime N: usize, value: @Vector(N, T)) @Vector(N, U) {
    @setFloatMode(.strict);
    const signed = @typeInfo(U).int.signedness == .signed;
    if (comptime T == f32 and @bitSizeOf(U) == 64) {
        const wide: @Vector(N, f64) = @floatCast(value);
        return fcvtSameWidthNeon(f64, U, N, wide);
    }
    const SameInt = @Int(if (signed) .signed else .unsigned, @bitSizeOf(T));
    const mid = fcvtSameWidthNeon(T, SameInt, N, value);
    if (comptime U == SameInt) return mid;
    return narrow_aarch64.narrowSat(SameInt, U, N, mid);
}

pub fn Of(comptime D: type) type {
    return struct {
        const T = D.T;
        const V = D.V;
        const N = D.N;

        fn requireFloat() void {
            if (@typeInfo(T) != .float) @compileError("zev floating operation requires floating elements");
        }

        /// Nearest integer, ties to even. Preserve sign on zero and preserve
        /// infinity and NaN bits; never change the thread's rounding mode.
        pub inline fn roundTiesEven(value: V) V {
            requireFloat();
            @setFloatMode(.strict);
            if (!@inComptime() and comptime numeric_x86.has_sse2)
                return numeric_x86.roundTiesEven(T, N, value);
            if (!@inComptime() and comptime has_neon)
                return roundTiesEvenNeon(T, N, value);
            const U = @Int(.unsigned, @bitSizeOf(T));
            const Bits = @Vector(N, U);
            const sign: Bits = @splat(@as(U, 1) << (@bitSizeOf(T) - 1));
            const bits: Bits = @bitCast(value);
            const magnitude: V = @bitCast(bits & ~sign);
            const limit = D.splat(if (T == f32) 0x1p23 else 0x1p52);
            const small = magnitude < limit;
            const safe = @select(T, small, magnitude, D.splat(0));
            const lower = @floor(safe);
            const fraction = safe - lower;
            const odd = lower != @floor(lower * D.splat(0.5)) * D.splat(2);
            const up = (fraction > D.splat(0.5)) | ((fraction == D.splat(0.5)) & odd);
            const rounded = @select(T, up, lower + D.splat(1), lower);
            const signed: V = @bitCast(@as(Bits, @bitCast(rounded)) | (bits & sign));
            return @select(T, small, signed, value);
        }

        /// Numeric conversion with Zig's @floatFromInt rounding semantics.
        /// The lane count stays fixed; this is distinct from bit reinterpretation.
        pub inline fn intToFloat(comptime U: type, value: V) D.rebind(U).V {
            blocks.requireElement(U);
            if (@typeInfo(T) != .int or @typeInfo(U) != .float)
                @compileError("zev intToFloat requires integer input and floating output");
            @setFloatMode(.strict);
            if (!@inComptime() and comptime convert_x86.supportsIntToFloat(T, U, N))
                return convert_x86.intToFloat(T, U, N, value);
            return @floatFromInt(value);
        }

        /// Truncate towards zero and clamp to U. NaN maps to zero; infinities
        /// saturate. Invalid lanes are replaced before @intFromFloat executes.
        pub inline fn floatToIntSat(comptime U: type, value: V) D.rebind(U).V {
            requireFloat();
            blocks.requireElement(U);
            if (@typeInfo(U) != .int) @compileError("zev floatToIntSat requires integer output");
            @setFloatMode(.strict);
            if (!@inComptime() and comptime convert_x86.supportsFloatToIntSat(T, U, N))
                return convert_x86.floatToIntSat(T, U, N, value);
            if (!@inComptime() and comptime has_neon and N >= 2)
                return floatToIntSatNeon(T, U, N, value);
            const UV = D.rebind(U).V;
            const signed = @typeInfo(U).int.signedness == .signed;
            const lower = D.splat(@floatFromInt(std.math.minInt(U)));
            // An exclusive power-of-two bound is exact even when maxInt(U)
            // itself rounds up in T (notably f32/i32 and f64/i64).
            const bound: u128 = @as(u128, 1) << (@bitSizeOf(U) - @as(usize, @intFromBool(signed)));
            const upper = D.splat(@floatFromInt(bound));
            const valid = (value >= lower) & (value < upper);
            const safe = @select(T, valid, value, D.splat(0));
            var result: UV = @intFromFloat(safe);
            result = @select(U, value < lower, @as(UV, @splat(std.math.minInt(U))), result);
            return @select(U, value >= upper, @as(UV, @splat(std.math.maxInt(U))), result);
        }
    };
}
