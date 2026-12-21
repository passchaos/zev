const std = @import("std");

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
