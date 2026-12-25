const std = @import("std");
const blocks = @import("../block.zig");
const convert_x86 = @import("convert_x86.zig");
const numeric_x86 = @import("numeric_x86.zig");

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
            if (!@inComptime() and comptime numeric_x86.has_sse41)
                return numeric_x86.roundTiesEven(T, N, value);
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
