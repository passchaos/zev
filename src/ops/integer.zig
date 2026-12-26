const std = @import("std");
const builtin = @import("builtin");
const arith_x86 = @import("arith_x86.zig");
const bits_x86 = @import("bits_x86.zig");

const llvm_sse2 = builtin.zig_backend == .stage2_llvm and builtin.cpu.arch == .x86_64 and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
const llvm_ssse3 = llvm_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3);
const llvm_avx2 = llvm_ssse3 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);
const llvm_neon = builtin.zig_backend == .stage2_llvm and builtin.cpu.arch == .aarch64 and
    std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);

inline fn pavgChunk(comptime U: type, comptime lanes: usize, a: @Vector(lanes, U), b: @Vector(lanes, U)) @Vector(lanes, U) {
    const V = @Vector(lanes, U);
    if (U == u8 and lanes == 32) return @extern(*const fn (V, V) callconv(.c) V, .{ .name = "llvm.x86.avx2.pavg.b" })(a, b);
    if (U == u16 and lanes == 16) return @extern(*const fn (V, V) callconv(.c) V, .{ .name = "llvm.x86.avx2.pavg.w" })(a, b);
    if (U == u8 and lanes == 16) return @extern(*const fn (V, V) callconv(.c) V, .{ .name = "llvm.x86.sse2.pavg.b" })(a, b);
    if (U == u16 and lanes == 8) return @extern(*const fn (V, V) callconv(.c) V, .{ .name = "llvm.x86.sse2.pavg.w" })(a, b);
    unreachable;
}

inline fn pavgUnsigned(comptime U: type, comptime N: usize, a: @Vector(N, U), b: @Vector(N, U)) @Vector(N, U) {
    const bytes = N * @sizeOf(U);
    const chunk_bytes: usize = if (comptime llvm_avx2 and bytes >= 32) 32 else 16;
    const lanes = chunk_bytes / @sizeOf(U);
    if (N == lanes) return pavgChunk(U, lanes, a, b);
    const Chunk = @Vector(lanes, U);
    const ca: [N / lanes]Chunk = @bitCast(a);
    const cb: [N / lanes]Chunk = @bitCast(b);
    var out: [N / lanes]Chunk = undefined;
    inline for (0..N / lanes) |i| out[i] = pavgChunk(U, lanes, ca[i], cb[i]);
    return @bitCast(out);
}

inline fn mulQ15ChunkX86(comptime lanes: usize, a: @Vector(lanes, i16), b: @Vector(lanes, i16)) @Vector(lanes, i16) {
    const V = @Vector(lanes, i16);
    if (comptime lanes == 16 or llvm_ssse3) {
        const name = if (lanes == 16) "llvm.x86.avx2.pmul.hr.sw" else "llvm.x86.ssse3.pmul.hr.sw.128";
        const rounded = @extern(*const fn (V, V) callconv(.c) V, .{ .name = name })(a, b);
        // VPMULHRSW wraps only when both operands are -32768.
        // Testing the operands lets LLVM fold the fix for known coefficients.
        const minimum: V = @splat(std.math.minInt(i16));
        return rounded -% @as(V, @intCast(@intFromBool((a == minimum) & (b == minimum))));
    }
    const U = @Vector(8, u16);
    const hi = @extern(*const fn (V, V) callconv(.c) V, .{ .name = "llvm.x86.sse2.pmulh.w" })(a, b);
    const lo: U = @as(U, @bitCast(a)) *% @as(U, @bitCast(b));
    const u: U = lo >> @splat(14);
    const carry: V = @bitCast(pavgChunk(u16, 8, u, @splat(0)));
    return (hi +| hi) +| carry;
}

inline fn mulQ15RoundSatX86(comptime N: usize, a: @Vector(N, i16), b: @Vector(N, i16)) @Vector(N, i16) {
    const lanes: usize = if (comptime llvm_avx2 and N >= 16) 16 else 8;
    if (comptime N >= lanes) {
        if (N == lanes) return mulQ15ChunkX86(lanes, a, b);
        const Chunk = @Vector(lanes, i16);
        const ca: [N / lanes]Chunk = @bitCast(a);
        const cb: [N / lanes]Chunk = @bitCast(b);
        var out: [N / lanes]Chunk = undefined;
        inline for (0..N / lanes) |i| out[i] = mulQ15ChunkX86(lanes, ca[i], cb[i]);
        return @bitCast(out);
    }
    const pad = [8]i32{ 0, 1, 2, 3, 0, 1, 2, 3 };
    const cut = [4]i32{ 0, 1, 2, 3 };
    const res8 = mulQ15ChunkX86(8, @shuffle(i16, a, undefined, pad), @shuffle(i16, b, undefined, pad));
    return @shuffle(i16, res8, undefined, cut);
}

inline fn mulAddPairsChunkX86(comptime lanes: usize, a: @Vector(lanes, i16), b: @Vector(lanes, i16)) @Vector(lanes / 2, i32) {
    const In = @Vector(lanes, i16);
    const Out = @Vector(lanes / 2, i32);
    const name = if (lanes == 16) "llvm.x86.avx2.pmadd.wd" else "llvm.x86.sse2.pmadd.wd";
    return @extern(*const fn (In, In) callconv(.c) Out, .{ .name = name })(a, b);
}

inline fn mulAddPairsX86(comptime N: usize, a: @Vector(N, i16), b: @Vector(N, i16)) @Vector(N / 2, i32) {
    const lanes: usize = if (comptime llvm_avx2 and N >= 16) 16 else 8;
    if (comptime N >= lanes) {
        if (N == lanes) return mulAddPairsChunkX86(lanes, a, b);
        const InChunk = @Vector(lanes, i16);
        const OutChunk = @Vector(lanes / 2, i32);
        const ca: [N / lanes]InChunk = @bitCast(a);
        const cb: [N / lanes]InChunk = @bitCast(b);
        var out: [N / lanes]OutChunk = undefined;
        inline for (0..N / lanes) |i| out[i] = mulAddPairsChunkX86(lanes, ca[i], cb[i]);
        return @bitCast(out);
    }
    const pad = [8]i32{ 0, 1, 2, 3, 0, 1, 2, 3 };
    const cut = [2]i32{ 0, 1 };
    const res4 = mulAddPairsChunkX86(8, @shuffle(i16, a, undefined, pad), @shuffle(i16, b, undefined, pad));
    return @shuffle(i32, res4, undefined, cut);
}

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
            if (!@inComptime() and comptime bits_x86.supportsMulHighBytes(T, D.N))
                return bits_x86.mulHighBytes(T, D.N, a, b);
            if (!@inComptime() and comptime arith_x86.supportsMulHigh(T, D.N))
                return arith_x86.mulHigh(T, D.N, a, b);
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
                if (comptime D.N >= 4 and llvm_sse2)
                    return mulQ15RoundSatX86(D.N, a, b);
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
            if (!@inComptime() and comptime D.N >= 4 and llvm_sse2)
                return mulAddPairsX86(D.N, a, b);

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
            if (!@inComptime() and comptime llvm_sse2 and D.N * @sizeOf(T) >= 16) {
                if (comptime T == u8 or T == u16)
                    return ~pavgUnsigned(T, D.N, ~a, ~b);
                if (comptime T == i8 or T == i16) {
                    const U = @Int(.unsigned, @bitSizeOf(T));
                    const UV = @Vector(D.N, U);
                    const bias: UV = @splat((@as(U, 1) << (@bitSizeOf(T) - 1)) - 1);
                    const au: UV = @bitCast(a);
                    const bu: UV = @bitCast(b);
                    return @bitCast(pavgUnsigned(U, D.N, au ^ bias, bu ^ bias) ^ bias);
                }
            }
            if (!@inComptime() and comptime arith_x86.supportsAverageI64(T, D.N))
                return arith_x86.averageFloorI64(D.N, a, b);
            // The exact average stays within T. Wrapping addition expresses
            // that proof without a redundant wide-vector overflow reduction.
            return (a & b) +% D.shiftRight(a ^ b, 1);
        }

        /// ceil((a+b)/2), without overflowing at either integer boundary.
        pub inline fn averageCeil(a: V, b: V) V {
            requireInt();
            if (!@inComptime() and comptime llvm_sse2 and D.N * @sizeOf(T) >= 16) {
                if (comptime T == u8 or T == u16)
                    return pavgUnsigned(T, D.N, a, b);
                if (comptime T == i8 or T == i16) {
                    const U = @Int(.unsigned, @bitSizeOf(T));
                    const UV = @Vector(D.N, U);
                    const bias: UV = @splat(@as(U, 1) << (@bitSizeOf(T) - 1));
                    const au: UV = @bitCast(a);
                    const bu: UV = @bitCast(b);
                    return @bitCast(pavgUnsigned(U, D.N, au ^ bias, bu ^ bias) ^ bias);
                }
            }
            if (!@inComptime() and comptime arith_x86.supportsAverageI64(T, D.N))
                return arith_x86.averageCeilI64(D.N, a, b);
            return (a | b) -% D.shiftRight(a ^ b, 1);
        }
    };
}
