const std = @import("std");
const builtin = @import("builtin");

/// Portable operations use Zig builtins or explicit combinations. A builtin does
/// not promise one machine instruction; that depends on the compiled target.
pub fn Of(comptime D: type) type {
    return struct {
        const T = D.T;
        const V = D.V;
        const N = D.N;

        fn requireInt() void {
            if (@typeInfo(T) != .int) @compileError("zev integer operation requires integer elements");
        }

        fn requireFloat() void {
            if (@typeInfo(T) != .float) @compileError("zev floating operation requires floating elements");
        }

        pub inline fn popCount(value: V) V {
            requireInt();
            return @intCast(@popCount(value));
        }

        pub inline fn clz(value: V) V {
            requireInt();
            return @intCast(@clz(value));
        }

        pub inline fn ctz(value: V) V {
            requireInt();
            return @intCast(@ctz(value));
        }

        pub inline fn byteSwap(value: V) V {
            requireInt();
            return @byteSwap(value);
        }

        pub inline fn bitReverse(value: V) V {
            requireInt();
            return @bitReverse(value);
        }

        /// Counts are typed to remain strictly below the element bit width.
        pub inline fn shiftLeft(value: V, count: std.math.Log2Int(T)) V {
            requireInt();
            return value << @as(@Vector(N, std.math.Log2Int(T)), @splat(count));
        }

        /// Signed elements use arithmetic right shift; unsigned elements use logical shift.
        pub inline fn shiftRight(value: V, count: std.math.Log2Int(T)) V {
            requireInt();
            if (comptime (builtin.cpu.arch.isWasm() or builtin.cpu.arch == .riscv64) and @bitSizeOf(T) < 32) {
                // Make the signedness explicit before LLVM legalizes a small
                // vector into scalar i32 lanes. Logical shifts must zero-extend;
                // stock RISC-V Debug also sign-extends a single subword lane.
                const Wide = if (@typeInfo(T).int.signedness == .signed) i32 else u32;
                const widened: @Vector(N, Wide) = @intCast(value);
                const padding: u5 = @intCast(32 - @bitSizeOf(T));
                // Align the source bits first so LLVM cannot narrow a plain
                // zext/shift/trunc back to the broken small-vector operation.
                const aligned = widened << @as(@Vector(N, u5), @splat(padding));
                const shifted = aligned >> @as(@Vector(N, u5), @splat(padding + @as(u5, @intCast(count))));
                // Right shift of aligned original bits stays within T's range.
                // Truncation avoids LLVM's invalid small-vector range-check DAG.
                return @truncate(shifted);
            }
            return value >> @as(@Vector(N, std.math.Log2Int(T)), @splat(count));
        }

        inline fn logicalRight(value: @Vector(N, @Int(.unsigned, @bitSizeOf(T))), count: std.math.Log2Int(T)) @Vector(N, @Int(.unsigned, @bitSizeOf(T))) {
            if (comptime (builtin.cpu.arch.isWasm() or builtin.cpu.arch == .riscv64) and @bitSizeOf(T) < 32) {
                const widened: @Vector(N, u32) = @intCast(value);
                const padding: u5 = @intCast(32 - @bitSizeOf(T));
                const aligned = widened << @as(@Vector(N, u5), @splat(padding));
                return @truncate(aligned >> @as(@Vector(N, u5), @splat(padding + @as(u5, @intCast(count)))));
            }
            return value >> @as(@Vector(N, std.math.Log2Int(T)), @splat(count));
        }

        pub inline fn rotateLeft(value: V, count: std.math.Log2Int(T)) V {
            requireInt();
            const U = @Vector(N, @Int(.unsigned, @bitSizeOf(T)));
            const Shift = @Vector(N, std.math.Log2Int(T));
            const bits: U = @bitCast(value);
            const shift: Shift = @splat(count);
            return @bitCast((bits << shift) | logicalRight(bits, 0 -% count));
        }

        pub inline fn rotateRight(value: V, count: std.math.Log2Int(T)) V {
            requireInt();
            return rotateLeft(value, 0 -% count);
        }

        pub inline fn saturatingAdd(a: V, b: V) V {
            requireInt();
            return a +| b;
        }

        pub inline fn saturatingSub(a: V, b: V) V {
            requireInt();
            return a -| b;
        }

        /// The minimum signed integer maps to the maximum positive integer.
        pub inline fn saturatingAbs(value: V) V {
            requireInt();
            if (@typeInfo(T).int.signedness == .unsigned) return value;
            return @select(T, value < D.splat(0), D.splat(0) -| value, value);
        }

        /// Explicitly fused, with one rounding. Separate multiply/add keep Zig semantics.
        pub inline fn fusedMulAdd(a: V, b: V, c: V) V {
            requireFloat();
            @setFloatMode(.strict);
            return @mulAdd(V, a, b, c);
        }

        pub inline fn sqrt(value: V) V {
            requireFloat();
            @setFloatMode(.strict);
            return @sqrt(value);
        }

        pub inline fn floor(value: V) V {
            requireFloat();
            return @floor(value);
        }

        pub inline fn ceil(value: V) V {
            requireFloat();
            return @ceil(value);
        }

        pub inline fn trunc(value: V) V {
            requireFloat();
            return @trunc(value);
        }

        /// Rounds halfway cases away from zero, matching Zig's @round.
        pub inline fn round(value: V) V {
            requireFloat();
            return @round(value);
        }

        /// Ignore one NaN. Two NaNs return a canonical quiet NaN.
        /// For two zeros, minNumber returns -0 if either input is -0.
        pub inline fn minNumber(a: V, b: V) V {
            requireFloat();
            @setFloatMode(.strict);
            const Bits = @Vector(N, @Int(.unsigned, @bitSizeOf(T)));
            const a_nan = a != a;
            const b_nan = b != b;
            const both_zero = (a == D.splat(0)) & (b == D.splat(0));
            var result = @select(T, a < b, a, b);
            result = @select(T, both_zero, @as(V, @bitCast(@as(Bits, @bitCast(a)) | @as(Bits, @bitCast(b)))), result);
            result = @select(T, b_nan, a, result);
            result = @select(T, a_nan, b, result);
            return @select(T, a_nan & b_nan, D.splat(std.math.nan(T)), result);
        }

        /// Ignore one NaN. Two NaNs return a canonical quiet NaN.
        /// For two zeros, maxNumber returns +0 if either input is +0.
        pub inline fn maxNumber(a: V, b: V) V {
            requireFloat();
            @setFloatMode(.strict);
            const Bits = @Vector(N, @Int(.unsigned, @bitSizeOf(T)));
            const a_nan = a != a;
            const b_nan = b != b;
            const both_zero = (a == D.splat(0)) & (b == D.splat(0));
            var result = @select(T, a > b, a, b);
            result = @select(T, both_zero, @as(V, @bitCast(@as(Bits, @bitCast(a)) & @as(Bits, @bitCast(b)))), result);
            result = @select(T, b_nan, a, result);
            result = @select(T, a_nan, b, result);
            return @select(T, a_nan & b_nan, D.splat(std.math.nan(T)), result);
        }

        pub inline fn wideningMul(comptime U: type, a: V, b: V) D.rebind(U).V {
            requireInt();
            if (@typeInfo(U) != .int or @bitSizeOf(U) < @bitSizeOf(T) * 2)
                @compileError("zev wideningMul requires at least twice the integer width");
            return D.widen(U, a) * D.widen(U, b);
        }

        pub inline fn pairwiseWideningAdd(comptime U: type, value: V) @import("block.zig").Block(U, .{ .fixed = N / 2 }).V {
            requireInt();
            if (N < 2 or @typeInfo(U) != .int or @bitSizeOf(U) <= @bitSizeOf(T) or
                @typeInfo(T).int.signedness != @typeInfo(U).int.signedness)
                @compileError("zev pairwiseWideningAdd requires at least two lanes and wider elements of the same signedness");
            var result: @Vector(N / 2, U) = undefined;
            inline for (0..N / 2) |i| result[i] = @as(U, value[i * 2]) + @as(U, value[i * 2 + 1]);
            return result;
        }

        pub inline fn interleaveLow(a: V, b: V) V {
            if (N == 1) return a;
            const permutation = comptime blk: {
                var indices: [N]i32 = undefined;
                for (0..N) |i| indices[i] = if (i % 2 == 0) @intCast(i / 2) else ~@as(i32, @intCast(i / 2));
                break :blk indices;
            };
            return @shuffle(T, a, b, permutation);
        }

        pub inline fn interleaveHigh(a: V, b: V) V {
            if (N == 1) return b;
            const permutation = comptime blk: {
                var indices: [N]i32 = undefined;
                for (0..N) |i| indices[i] = if (i % 2 == 0) @intCast(N / 2 + i / 2) else ~@as(i32, @intCast(N / 2 + i / 2));
                break :blk indices;
            };
            return @shuffle(T, a, b, permutation);
        }

        pub inline fn deinterleaveEven(a: V, b: V) V {
            if (N == 1) return a;
            const permutation = comptime blk: {
                var indices: [N]i32 = undefined;
                for (0..N) |i| indices[i] = if (i < N / 2) @intCast(i * 2) else ~@as(i32, @intCast((i - N / 2) * 2));
                break :blk indices;
            };
            return @shuffle(T, a, b, permutation);
        }

        pub inline fn deinterleaveOdd(a: V, b: V) V {
            if (N == 1) return b;
            const permutation = comptime blk: {
                var indices: [N]i32 = undefined;
                for (0..N) |i| indices[i] = if (i < N / 2) @intCast(i * 2 + 1) else ~@as(i32, @intCast((i - N / 2) * 2 + 1));
                break :blk indices;
            };
            return @shuffle(T, a, b, permutation);
        }

        /// Stable compaction to low lanes; remaining lanes are positive zero.
        pub inline fn compress(mask: D.Mask, value: V) V {
            var result: [N]T = @splat(0);
            _ = D.compressStore(&result, mask, value);
            return result;
        }

        /// Packed low lanes are copied into selected positions, preserving bits.
        pub inline fn expand(mask: D.Mask, compacted: V, fill: T) V {
            const selected: [N]bool = mask.lanes;
            const values: [N]T = compacted;
            var result: [N]T = @splat(fill);
            var read: usize = 0;
            for (0..N) |i| if (selected[i]) {
                result[i] = values[read];
                read += 1;
            };
            return result;
        }
    };
}
