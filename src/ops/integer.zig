const std = @import("std");
const builtin = @import("builtin");

const llvm_avx2 = builtin.zig_backend == .stage2_llvm and builtin.cpu.arch == .x86_64 and
    std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);
const llvm_neon = builtin.zig_backend == .stage2_llvm and builtin.cpu.arch == .aarch64 and
    std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);

/// Exact integer combinations. Wide products may require multiple instructions.
pub fn Of(comptime D: type) type {
    return struct {
        const T = D.T;
        const V = D.V;

        fn requireInt() void {
            if (@typeInfo(T) != .int) @compileError("zev integer operation requires integer elements");
        }

        /// High half of the full signed or unsigned product. Signed products
        /// use arithmetic shift, so a negative fractional result rounds down.
        pub inline fn mulHigh(a: V, b: V) V {
            requireInt();
            const Wide = @Int(@typeInfo(T).int.signedness, 2 * @bitSizeOf(T));
            const WV = @Vector(D.N, Wide);
            // Every T*T product fits Wide; no runtime vector overflow check is needed.
            const product = @as(WV, @intCast(a)) *% @as(WV, @intCast(b));
            return @truncate(product >> @as(@Vector(D.N, std.math.Log2Int(Wide)), @splat(@bitSizeOf(T))));
        }

        /// Signed Q15 product: saturate each (a*b + 16384) >> 15 to i16.
        /// Halfway products round toward positive infinity.
        pub inline fn mulQ15RoundSat(a: V, b: V) V {
            if (comptime T != i16) @compileError("zev mulQ15RoundSat requires i16 elements");
            if (!@inComptime()) {
                if (comptime D.N == 16 and llvm_avx2) {
                    const rounded = @extern(*const fn (V, V) callconv(.c) V, .{
                        .name = "llvm.x86.avx2.pmul.hr.sw",
                    })(a, b);
                    // VPMULHRSW wraps only when both operands are -32768.
                    // Testing the operands lets LLVM fold the fix for known coefficients.
                    const minimum: V = @splat(std.math.minInt(i16));
                    // Subtracting one from the wrapped minimum produces maxInt(i16).
                    return rounded -% @as(V, @intCast(@intFromBool((a == minimum) & (b == minimum))));
                }
                if (comptime (D.N == 4 or D.N == 8) and llvm_neon)
                    return @extern(*const fn (V, V) callconv(.c) V, .{
                        .name = if (D.N == 4) "llvm.aarch64.neon.sqrdmulh.v4i16" else "llvm.aarch64.neon.sqrdmulh.v8i16",
                    })(a, b);
            }

            const Wide = D.rebind(i32);
            const product = D.widen(i32, a) *% D.widen(i32, b);
            const rounded = Wide.shiftRight(product +% Wide.splat(16384), 15);
            // Rounded products range from -32767 to 32768.
            const saturated: Wide.V = @min(rounded, Wide.splat(std.math.maxInt(i16)));
            return @truncate(saturated);
        }

        /// Multiply corresponding i16 lanes, then sum adjacent pairs modulo 2^32.
        /// Result lane i contains the sum of the products at lanes 2*i and 2*i+1.
        pub inline fn mulAddPairs(a: V, b: V) @Vector(D.N / 2, i32) {
            if (comptime T != i16 or D.N < 2) @compileError("zev mulAddPairs requires at least two i16 lanes");
            if (!@inComptime() and comptime D.N == 16 and llvm_avx2)
                return @extern(*const fn (V, V) callconv(.c) @Vector(8, i32), .{
                    .name = "llvm.x86.avx2.pmadd.wd",
                })(a, b);

            const pairs = comptime blk: {
                var even: [D.N / 2]i32 = undefined;
                var odd: [D.N / 2]i32 = undefined;
                for (&even, &odd, 0..) |*e, *o, i| {
                    e.* = @intCast(2 * i);
                    o.* = e.* + 1;
                }
                break :blk .{ even, odd };
            };
            const product = D.widen(i32, a) *% D.widen(i32, b);
            return @shuffle(i32, product, undefined, pairs[0]) +% @shuffle(i32, product, undefined, pairs[1]);
        }

        /// floor((a+b)/2), without overflowing at either integer boundary.
        pub inline fn averageFloor(a: V, b: V) V {
            requireInt();
            // The exact average stays within T. Wrapping addition expresses
            // that proof without a redundant wide-vector overflow reduction.
            return (a & b) +% D.shiftRight(a ^ b, 1);
        }

        /// ceil((a+b)/2), without overflowing at either integer boundary.
        pub inline fn averageCeil(a: V, b: V) V {
            requireInt();
            return averageFloor(a, b) +% ((a ^ b) & D.splat(1));
        }
    };
}
