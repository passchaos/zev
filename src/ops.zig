const std = @import("std");
const builtin = @import("builtin");
const arith_x86 = @import("ops/arith_x86.zig");
const bits_x86 = @import("ops/bits_x86.zig");
const compact_wide_x86 = @import("ops/compact_wide_x86.zig");
const compact_word_x86 = @import("ops/compact_word_x86.zig");
const compact_sse_x86 = @import("ops/compact_sse_x86.zig");
const compact_aarch64 = @import("ops/compact_aarch64.zig");
const compact_x86 = @import("ops/compact_x86.zig");
const expand_x86 = @import("ops/expand_x86.zig");
const insert_x86 = @import("ops/insert_x86.zig");
const insert_aarch64 = @import("ops/insert_aarch64.zig");
const numeric_x86 = @import("ops/numeric_x86.zig");
const has_neon = builtin.zig_backend == .stage2_llvm and builtin.cpu.arch == .aarch64 and
    std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);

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
            if (!@inComptime() and comptime bits_x86.supportsPopCount(T, N))
                return bits_x86.popCount(T, N, value);
            return @intCast(@popCount(value));
        }

        inline fn clz64Neon(comptime W: usize, value: @Vector(W, T)) @Vector(W, T) {
            if (comptime W == 2) {
                const u32s: @Vector(4, u32) = @bitCast(value);
                const c: @Vector(4, u32) = @clz(u32s);
                const hi: @Vector(2, u64) = @shuffle(u32, c, undefined, [2]i32{ 1, 3 });
                const lo: @Vector(2, u64) = @shuffle(u32, c, undefined, [2]i32{ 0, 2 });
                return @bitCast(@select(u64, hi == @as(@Vector(2, u64), @splat(32)), hi + lo, hi));
            }
            const chunks: [W / 2]@Vector(2, T) = @bitCast(value);
            var out: [W / 2]@Vector(2, T) = undefined;
            inline for (0..W / 2) |i| out[i] = clz64Neon(2, chunks[i]);
            return @bitCast(out);
        }

        pub inline fn clz(value: V) V {
            requireInt();
            if (!@inComptime() and comptime bits_x86.supportsClz(T, N))
                return bits_x86.clz(T, N, value);
            if (!@inComptime() and comptime has_neon and @sizeOf(T) == 8 and N >= 2)
                return clz64Neon(N, value);
            return @intCast(@clz(value));
        }

        pub inline fn ctz(value: V) V {
            requireInt();
            if (!@inComptime() and comptime bits_x86.supportsCtz(T, N))
                return bits_x86.ctz(T, N, value);
            if (!@inComptime() and comptime has_neon and @sizeOf(T) == 8 and N >= 2)
                return clz64Neon(N, @bitReverse(value));
            return @intCast(@ctz(value));
        }

        pub inline fn byteSwap(value: V) V {
            requireInt();
            if (!@inComptime() and comptime bits_x86.supportsByteSwap(T, N))
                return bits_x86.byteSwap(T, N, value);
            return @byteSwap(value);
        }

        pub inline fn bitReverse(value: V) V {
            requireInt();
            if (!@inComptime() and comptime bits_x86.supportsByteSwap(T, N))
                return bits_x86.bitReverse(T, N, value);
            return @bitReverse(value);
        }

        /// Counts are typed to remain strictly below the element bit width.
        pub inline fn shiftLeft(value: V, count: std.math.Log2Int(T)) V {
            requireInt();
            if (!@inComptime() and comptime bits_x86.supportsShift(T, N))
                return bits_x86.shiftLeft(T, N, value, count);
            return value << @as(@Vector(N, std.math.Log2Int(T)), @splat(count));
        }

        /// Signed elements use arithmetic right shift; unsigned elements use logical shift.
        pub inline fn shiftRight(value: V, count: std.math.Log2Int(T)) V {
            requireInt();
            if (!@inComptime() and comptime bits_x86.supportsShift(T, N))
                return bits_x86.shiftRight(T, N, value, count);
            return rightShiftBits(T, value, count);
        }

        inline fn rightShiftBits(comptime Element: type, value: @Vector(N, Element), count: std.math.Log2Int(Element)) @Vector(N, Element) {
            const wide_bits = if (builtin.cpu.arch == .riscv64) 64 else 32;
            if (comptime (builtin.cpu.arch.isWasm() or builtin.cpu.arch == .riscv64) and @bitSizeOf(Element) < wide_bits) {
                // Align to the scalar register width before vector legalization.
                // Stock RV64 Debug can shift a sign-extended u32 as a full u64;
                // Wasm subword shifts also need explicit signedness and width.
                const Wide = @Int(@typeInfo(Element).int.signedness, wide_bits);
                const Shift = std.math.Log2Int(Wide);
                const widened: @Vector(N, Wide) = @intCast(value);
                const padding: Shift = @intCast(wide_bits - @bitSizeOf(Element));
                // Align the source bits first so LLVM cannot narrow a plain
                // zext/shift/trunc back to the broken small-vector operation.
                const aligned = widened << @as(@Vector(N, Shift), @splat(padding));
                const shifted = aligned >> @as(@Vector(N, Shift), @splat(padding + @as(Shift, @intCast(count))));
                // Right shift of aligned bits stays within Element's range.
                // Truncation avoids LLVM's invalid small-vector range-check DAG.
                return @truncate(shifted);
            }
            return value >> @as(@Vector(N, std.math.Log2Int(Element)), @splat(count));
        }

        inline fn logicalRight(value: @Vector(N, @Int(.unsigned, @bitSizeOf(T))), count: std.math.Log2Int(T)) @Vector(N, @Int(.unsigned, @bitSizeOf(T))) {
            return rightShiftBits(@Int(.unsigned, @bitSizeOf(T)), value, count);
        }

        pub inline fn rotateLeft(value: V, count: std.math.Log2Int(T)) V {
            requireInt();
            if (!@inComptime() and comptime bits_x86.supportsShift(T, N))
                return bits_x86.rotateLeft(T, N, value, count);
            const U = @Vector(N, @Int(.unsigned, @bitSizeOf(T)));
            const Shift = @Vector(N, std.math.Log2Int(T));
            const bits: U = @bitCast(value);
            const shift: Shift = @splat(count);
            return @bitCast((bits << shift) | logicalRight(bits, 0 -% count));
        }

        pub inline fn rotateRight(value: V, count: std.math.Log2Int(T)) V {
            requireInt();
            if (!@inComptime() and comptime bits_x86.supportsShift(T, N))
                return bits_x86.rotateRight(T, N, value, count);
            return rotateLeft(value, 0 -% count);
        }

        pub inline fn saturatingAdd(a: V, b: V) V {
            requireInt();
            if (!@inComptime() and comptime arith_x86.supportsSaturatingAdd(T, N))
                return arith_x86.saturatingAdd(T, N, a, b);
            return a +| b;
        }

        pub inline fn saturatingSub(a: V, b: V) V {
            requireInt();
            if (!@inComptime() and comptime arith_x86.supportsSaturatingSub(T, N))
                return arith_x86.saturatingSub(T, N, a, b);
            return a -| b;
        }

        inline fn sqabsChunkNeon(v: @Vector(16 / @sizeOf(T), T)) @Vector(16 / @sizeOf(T), T) {
            const C = @Vector(16 / @sizeOf(T), T);
            const name = switch (T) {
                i8 => "llvm.aarch64.neon.sqabs.v16i8",
                i16 => "llvm.aarch64.neon.sqabs.v8i16",
                i32 => "llvm.aarch64.neon.sqabs.v4i32",
                i64 => "llvm.aarch64.neon.sqabs.v2i64",
                else => unreachable,
            };
            return @extern(*const fn (C) callconv(.c) C, .{ .name = name })(v);
        }

        /// The minimum signed integer maps to the maximum positive integer.
        pub inline fn saturatingAbs(value: V) V {
            requireInt();
            if (@typeInfo(T).int.signedness == .unsigned) return value;
            if (!@inComptime() and comptime bits_x86.supportsSaturatingAbs(T))
                return bits_x86.saturatingAbs(T, N, value);
            if (!@inComptime() and comptime has_neon and N * @sizeOf(T) >= 16) {
                const lanes = 16 / @sizeOf(T);
                if (N == lanes) return sqabsChunkNeon(value);
                const chunks: [N / lanes]@Vector(lanes, T) = @bitCast(value);
                var out: [N / lanes]@Vector(lanes, T) = undefined;
                inline for (0..N / lanes) |i| out[i] = sqabsChunkNeon(chunks[i]);
                return @bitCast(out);
            }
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
            if (!@inComptime() and comptime numeric_x86.has_sse2 and !numeric_x86.has_sse41)
                return numeric_x86.roundOp(.floor, T, N, value);
            return @floor(value);
        }

        pub inline fn ceil(value: V) V {
            requireFloat();
            if (!@inComptime() and comptime numeric_x86.has_sse2 and !numeric_x86.has_sse41)
                return numeric_x86.roundOp(.ceil, T, N, value);
            return @ceil(value);
        }

        pub inline fn trunc(value: V) V {
            requireFloat();
            if (!@inComptime() and comptime numeric_x86.has_sse2 and !numeric_x86.has_sse41)
                return numeric_x86.roundOp(.trunc, T, N, value);
            return @trunc(value);
        }

        /// Rounds halfway cases away from zero, matching Zig's @round.
        pub inline fn round(value: V) V {
            requireFloat();
            if (!@inComptime() and comptime numeric_x86.has_sse2 and !numeric_x86.has_sse41)
                return numeric_x86.roundOp(.round, T, N, value);
            return @round(value);
        }

        inline fn minMaxNumChunkNeon(comptime is_max: bool, a: @Vector(16 / @sizeOf(T), T), b: @Vector(16 / @sizeOf(T), T)) @Vector(16 / @sizeOf(T), T) {
            @setFloatMode(.strict);
            const C = @Vector(16 / @sizeOf(T), T);
            const name = if (T == f32)
                (if (is_max) "llvm.maxnum.v4f32" else "llvm.minnum.v4f32")
            else
                (if (is_max) "llvm.maxnum.v2f64" else "llvm.minnum.v2f64");
            const m = @extern(*const fn (C, C) callconv(.c) C, .{ .name = name })(a, b);
            const a_ord = a == a;
            const b_ord = b == b;
            var res = @select(T, a_ord, m, b);
            res = @select(T, b_ord, res, a);
            return @select(T, a_ord | b_ord, res, @as(C, @splat(std.math.nan(T))));
        }

        /// Ignore one NaN. Two NaNs return a canonical quiet NaN.
        /// For two zeros, minNumber returns -0 if either input is -0.
        pub inline fn minNumber(a: V, b: V) V {
            requireFloat();
            @setFloatMode(.strict);
            if (!@inComptime() and comptime numeric_x86.has_sse2 and N * @sizeOf(T) >= 16)
                return numeric_x86.minMaxNumber(false, T, N, a, b);
            if (!@inComptime() and comptime has_neon and N * @sizeOf(T) >= 16) {
                const lanes = 16 / @sizeOf(T);
                if (N == lanes) return minMaxNumChunkNeon(false, a, b);
                const ca: [N / lanes]@Vector(lanes, T) = @bitCast(a);
                const cb: [N / lanes]@Vector(lanes, T) = @bitCast(b);
                var out: [N / lanes]@Vector(lanes, T) = undefined;
                inline for (0..N / lanes) |i| out[i] = minMaxNumChunkNeon(false, ca[i], cb[i]);
                return @bitCast(out);
            }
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
            if (!@inComptime() and comptime numeric_x86.has_sse2 and N * @sizeOf(T) >= 16)
                return numeric_x86.minMaxNumber(true, T, N, a, b);
            if (!@inComptime() and comptime has_neon and N * @sizeOf(T) >= 16) {
                const lanes = 16 / @sizeOf(T);
                if (N == lanes) return minMaxNumChunkNeon(true, a, b);
                const ca: [N / lanes]@Vector(lanes, T) = @bitCast(a);
                const cb: [N / lanes]@Vector(lanes, T) = @bitCast(b);
                var out: [N / lanes]@Vector(lanes, T) = undefined;
                inline for (0..N / lanes) |i| out[i] = minMaxNumChunkNeon(true, ca[i], cb[i]);
                return @bitCast(out);
            }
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
            if (!@inComptime() and comptime arith_x86.supportsWideningMul(T, U, N))
                return arith_x86.wideningMul(T, U, N, a, b);
            return D.widen(U, a) * D.widen(U, b);
        }

        inline fn addlpChunkNeon(comptime Mid: type, v: @Vector(16 / @sizeOf(T), T)) @Vector(8 / @sizeOf(T), Mid) {
            const In = @Vector(16 / @sizeOf(T), T);
            const Out = @Vector(8 / @sizeOf(T), Mid);
            const name = switch (T) {
                u8 => "llvm.aarch64.neon.uaddlp.v8i16.v16i8",
                i8 => "llvm.aarch64.neon.saddlp.v8i16.v16i8",
                u16 => "llvm.aarch64.neon.uaddlp.v4i32.v8i16",
                i16 => "llvm.aarch64.neon.saddlp.v4i32.v8i16",
                u32 => "llvm.aarch64.neon.uaddlp.v2i64.v4i32",
                i32 => "llvm.aarch64.neon.saddlp.v2i64.v4i32",
                else => unreachable,
            };
            return @extern(*const fn (In) callconv(.c) Out, .{ .name = name })(v);
        }

        pub inline fn pairwiseWideningAdd(comptime U: type, value: V) @import("block.zig").Block(U, .{ .fixed = N / 2 }).V {
            requireInt();
            if (N < 2 or @typeInfo(U) != .int or @bitSizeOf(U) <= @bitSizeOf(T) or
                @typeInfo(T).int.signedness != @typeInfo(U).int.signedness)
                @compileError("zev pairwiseWideningAdd requires at least two lanes and wider elements of the same signedness");
            if (!@inComptime() and comptime bits_x86.supportsPairwise(T, N))
                return bits_x86.pairwiseWideningAdd(T, U, N, value);
            if (!@inComptime() and comptime has_neon and @sizeOf(T) <= 4 and N * @sizeOf(T) >= 16) {
                const Mid = @Int(@typeInfo(T).int.signedness, 2 * @bitSizeOf(T));
                const lanes = 16 / @sizeOf(T);
                const mid_vec: @Vector(N / 2, Mid) = if (N == lanes)
                    addlpChunkNeon(Mid, value)
                else blk: {
                    const chunks: [N / lanes]@Vector(lanes, T) = @bitCast(value);
                    var out: [N / lanes]@Vector(lanes / 2, Mid) = undefined;
                    inline for (0..N / lanes) |i| out[i] = addlpChunkNeon(Mid, chunks[i]);
                    break :blk @bitCast(out);
                };
                if (comptime U == Mid) return mid_vec;
                return @intCast(mid_vec);
            }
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
            if (!@inComptime() and comptime compact_wide_x86.supportsBlock(T, N))
                return compact_wide_x86.compress(T, N, value, @truncate(mask.toBits()));
            if (!@inComptime() and comptime compact_word_x86.supported(T, N))
                return compact_word_x86.compress(T, N, value, @truncate(mask.toBits()));
            if (!@inComptime() and comptime compact_x86.supported(T, N))
                return compact_x86.compress(T, N, value, @truncate(mask.toBits()));
            if (!@inComptime() and comptime compact_sse_x86.supported(T, N))
                return compact_sse_x86.compress(T, N, value, @truncate(mask.toBits()));
            if (!@inComptime() and comptime compact_aarch64.supported(T, N))
                return compact_aarch64.compress(T, N, value, @truncate(mask.toBits()));
            const network = @import("ops/compact_network_x86.zig");
            if (!@inComptime() and comptime network.supported(T, N))
                return network.compress(T, N, value, @truncate(mask.toBits()));
            var result: [N]T = @splat(0);
            _ = D.compressStore(&result, mask, value);
            return result;
        }

        /// Place inserted at position, moving the suffix one lane toward higher
        /// indices and dropping the old last lane. All bit patterns are preserved.
        pub inline fn insertAndShiftRight(value: V, position: std.math.IntFittingRange(0, N - 1), inserted: T) V {
            if (N == 1) return @splat(inserted);
            if (!@inComptime() and comptime insert_x86.supported(T, N))
                return insert_x86.insert(T, N, value, position, inserted);
            if (!@inComptime() and comptime insert_aarch64.supported(T, N))
                return insert_aarch64.insert(T, N, value, position, inserted);
            if (N == 2) {
                const v0 = value[0];
                return .{
                    if (position == 0) inserted else v0,
                    if (position == 0) v0 else inserted,
                };
            }
            const indices = comptime std.simd.iota(u8, N);
            const preceding = comptime blk: {
                var order: [N]i32 = undefined;
                for (&order, 0..) |*slot, i| slot.* = @intCast(i -| 1);
                break :blk order;
            };
            const at: @Vector(N, u8) = @splat(position);
            const shifted = @shuffle(T, value, undefined, preceding);
            const suffix = @select(T, indices == at, @as(V, @splat(inserted)), shifted);
            return @select(T, indices < at, value, suffix);
        }

        /// Packed low lanes are copied into selected positions, preserving bits.
        pub inline fn expand(mask: D.Mask, compacted: V, fill: T) V {
            if (!@inComptime() and comptime expand_x86.supported(T, N))
                return expand_x86.expand(T, N, compacted, @truncate(mask.toBits()), fill);
            if (!@inComptime() and comptime compact_sse_x86.supported(T, N))
                return compact_sse_x86.expand(T, N, compacted, @truncate(mask.toBits()), fill);
            if (!@inComptime() and comptime compact_aarch64.supported(T, N))
                return compact_aarch64.expand(T, N, compacted, @truncate(mask.toBits()), fill);
            const group = @import("ops/expand_group_x86.zig");
            if (!@inComptime() and comptime group.supported(T, N))
                return group.expand(T, N, compacted, @truncate(mask.toBits()), fill);
            const network = @import("ops/compact_network_x86.zig");
            if (!@inComptime() and comptime network.supportedExpand(T, N))
                return network.expand(T, N, compacted, @truncate(mask.toBits()), fill);
            const selected: [N]bool = mask.lanes;
            const values: [N]T = compacted;
            return expandSelected(selected, values, fill);
        }

        /// Reads the first mask.count() elements into selected lanes in lane order.
        /// The source must contain that many readable elements. Unselected lanes
        /// receive fill. Source and fill bit patterns are preserved.
        /// An empty mask performs no source access.
        pub inline fn expandLoad(src: []const T, mask: D.Mask, fill: T) V {
            if (!@inComptime() and comptime expand_x86.supported(T, N))
                return expand_x86.load(T, N, src, @truncate(mask.toBits()), fill);
            if (!@inComptime() and comptime compact_sse_x86.supported(T, N))
                return compact_sse_x86.load(T, N, src, @truncate(mask.toBits()), fill);
            if (!@inComptime() and comptime compact_aarch64.supported(T, N))
                return compact_aarch64.load(T, N, src, @truncate(mask.toBits()), fill);
            const group = @import("ops/expand_group_x86.zig");
            if (!@inComptime() and comptime group.supported(T, N))
                return group.load(T, N, src, @truncate(mask.toBits()), fill);
            const network = @import("ops/compact_network_x86.zig");
            if (!@inComptime() and comptime network.supportedExpand(T, N))
                return network.load(T, N, src, @truncate(mask.toBits()), fill);
            return expandSelected(mask.lanes, src, fill);
        }

        inline fn expandSelected(selected: [N]bool, src: anytype, fill: T) V {
            var result: [N]T = @splat(fill);
            var read: usize = 0;
            for (0..N) |i| if (selected[i]) {
                result[i] = src[read];
                read += 1;
            };
            return result;
        }
    };
}
