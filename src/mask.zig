const std = @import("std");
const builtin = @import("builtin");

const is_x86_llvm = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const is_aarch64_llvm = builtin.cpu.arch == .aarch64 and builtin.zig_backend == .stage2_llvm;
const aarch64_has_neon = is_aarch64_llvm and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
const x86_has_sse2 = is_x86_llvm and std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
const x86_has_popcnt = is_x86_llvm and std.Target.x86.featureSetHas(builtin.cpu.features, .popcnt);
const x86_has_avx2 = is_x86_llvm and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);
const x86_needs_bsf = is_x86_llvm and !std.Target.x86.featureSetHas(builtin.cpu.features, .bmi);

inline fn psadbw128(a: @Vector(16, u8), b: @Vector(16, u8)) @Vector(2, u64) {
    return @bitCast(@extern(*const fn (@Vector(16, u8), @Vector(16, u8)) callconv(.c) @Vector(2, i64), .{
        .name = "llvm.x86.sse2.psad.bw",
    })(a, b));
}

inline fn neonMaskBytes(comptime N: usize, lanes: @Vector(N, bool)) @Vector(N, u8) {
    return @bitCast(@select(i8, lanes, @as(@Vector(N, i8), @splat(-1)), @as(@Vector(N, i8), @splat(0))));
}

inline fn neonAddv8(v: @Vector(8, u8)) usize {
    const r = asm ("addv b0, %[v].8b"
        : [out] "={v0}" (-> @Vector(8, u8)),
        : [v] "w" (v),
    );
    return r[0];
}

inline fn neonAddv16(v: @Vector(16, u8)) usize {
    const r = asm ("addv b0, %[v].16b"
        : [out] "={v0}" (-> @Vector(16, u8)),
        : [v] "w" (v),
    );
    return r[0];
}

inline fn neonShrn4(v: @Vector(16, u8)) u64 {
    const u16s: @Vector(8, u16) = @bitCast(v);
    const nibbles: @Vector(8, u8) = @truncate(u16s >> @splat(4));
    return @bitCast(nibbles);
}

inline fn neonFromBits(comptime N: usize, bits: u64) @Vector(N, bool) {
    @setEvalBranchQuota(100_000);
    if (comptime N <= 8) {
        const b: u8 = @truncate(bits);
        const dup: @Vector(N, u8) = @splat(b);
        const weights = comptime blk: {
            var w: [N]u8 = undefined;
            for (0..N) |i| w[i] = @as(u8, 1) << @intCast(i);
            break :blk @as(@Vector(N, u8), w);
        };
        return (dup & weights) != @as(@Vector(N, u8), @splat(0));
    }
    if (comptime N == 16) {
        const raw: @Vector(8, u8) = @bitCast(bits);
        const idx = @Vector(16, i32){ 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 1 };
        const dup = @shuffle(u8, raw, undefined, idx);
        const weights = @Vector(16, u8){ 1, 2, 4, 8, 16, 32, 64, 128, 1, 2, 4, 8, 16, 32, 64, 128 };
        return (dup & weights) != @as(@Vector(16, u8), @splat(0));
    }
    if (comptime N == 32) {
        return std.simd.join(neonFromBits(16, bits), neonFromBits(16, bits >> 16));
    }
    return std.simd.join(neonFromBits(32, bits), neonFromBits(32, bits >> 32));
}

inline fn neonCount(comptime N: usize, lanes: @Vector(N, bool)) usize {
    if (comptime N == 2) {
        const ones: @Vector(2, u32) = @intFromBool(lanes);
        return ones[0] + ones[1];
    }
    if (comptime N == 4) {
        const ones: @Vector(4, u16) = @intFromBool(lanes);
        const r = asm ("addv h0, %[v].4h"
            : [out] "={v0}" (-> @Vector(4, u16)),
            : [v] "w" (ones),
        );
        return r[0];
    }
    if (comptime N == 8) {
        const ones: @Vector(8, u8) = @intFromBool(lanes);
        return neonAddv8(ones);
    }
    if (comptime N == 16) {
        const ones: @Vector(16, u8) = @intFromBool(lanes);
        return neonAddv16(ones);
    }
    if (comptime N == 32) {
        const b = neonMaskBytes(32, lanes);
        const lo = std.simd.extract(b, 0, 16);
        const hi = std.simd.extract(b, 16, 16);
        return neonAddv16((@as(@Vector(16, u8), @splat(0)) -% lo) -% hi);
    }
    const b = neonMaskBytes(64, lanes);
    const v0 = std.simd.extract(b, 0, 16);
    const v1 = std.simd.extract(b, 16, 16);
    const v2 = std.simd.extract(b, 32, 16);
    const v3 = std.simd.extract(b, 48, 16);
    return neonAddv16(((@as(@Vector(16, u8), @splat(0)) -% v0) -% v1) -% (v2 +% v3));
}

inline fn neonFirst(comptime N: usize, lanes: @Vector(N, bool)) ?usize {
    if (comptime N == 2) {
        const u32s: @Vector(2, u32) = @bitCast(@select(i32, lanes, @as(@Vector(2, i32), @splat(-1)), @as(@Vector(2, i32), @splat(0))));
        const mask64: u64 = @bitCast(u32s);
        if (mask64 == 0) return null;
        return @ctz(mask64) >> 5;
    }
    if (comptime N == 4) {
        const u16s: @Vector(4, u16) = @bitCast(@select(i16, lanes, @as(@Vector(4, i16), @splat(-1)), @as(@Vector(4, i16), @splat(0))));
        const mask64: u64 = @bitCast(u16s);
        if (mask64 == 0) return null;
        return @ctz(mask64) >> 4;
    }
    if (comptime N == 8) {
        const mask64: u64 = @bitCast(neonMaskBytes(8, lanes));
        if (mask64 == 0) return null;
        return @ctz(mask64) >> 3;
    }
    if (comptime N == 16) {
        const mask64 = neonShrn4(neonMaskBytes(16, lanes));
        if (mask64 == 0) return null;
        return @ctz(mask64) >> 2;
    }
    if (comptime N == 32) {
        const b = neonMaskBytes(32, lanes);
        const lo = neonShrn4(std.simd.extract(b, 0, 16));
        if (lo != 0) return @ctz(lo) >> 2;
        const hi = neonShrn4(std.simd.extract(b, 16, 16));
        if (hi != 0) return 16 + (@ctz(hi) >> 2);
        return null;
    }
    const b = neonMaskBytes(64, lanes);
    inline for (0..4) |chunk| {
        const mask64 = neonShrn4(std.simd.extract(b, chunk * 16, 16));
        if (mask64 != 0) return chunk * 16 + (@ctz(mask64) >> 2);
    }
    return null;
}

// Plain x86-64 BSF avoids LLVM emitting `rep bsf` (decoded as BMI1 tzcnt) on
// targets without BMI (baseline, x86_64_v2, baseline+avx2+popcnt).
inline fn ctzNonZero(comptime Wide: type, bits: Wide) usize {
    if (!@inComptime() and comptime x86_needs_bsf) {
        if (comptime Wide == u32) {
            return asm ("bsfl %[bits], %[idx]"
                : [idx] "=r" (-> u32),
                : [bits] "r" (bits),
            );
        }
        return asm ("bsfq %[bits], %[idx]"
            : [idx] "=r" (-> u64),
            : [bits] "r" (bits),
        );
    }
    return @ctz(bits);
}

/// The descriptor is part of the type identity, even for equal lane counts.
pub fn Of(comptime D: type) type {
    return struct {
        const Self = @This();
        // LLVM packs x86_64 boolean vectors with lane zero at the low bit across
        // SSE2, SSE4.2, and AVX2 targets.
        const native_bits = is_x86_llvm and D.N >= 2 and D.N <= 64;
        const neon_bits = aarch64_has_neon and D.N >= 2 and D.N <= 64;
        // On AVX2, 16x16-bit comparisons live in a 256-bit YMM register; reading
        // vpmovmskb directly and halving avoids cross-lane vextracti128 + vpacksswb.
        const avx2_word16_bytes = x86_has_avx2 and @sizeOf(D.T) == 2 and D.N == 16;
        // On SSE2 without hardware POPCNT (x86-64 baseline), 16-lane mask counts
        // lower to psubb + psadbw + paddq instead of a 19-instruction GPR SWAR
        // popcount, winning on both vector-predicate and fromBits origins.
        const sse2_psad16_count = x86_has_sse2 and !x86_has_popcnt and D.N == 16;
        lanes: @Vector(D.N, bool),

        inline fn word16ByteBits(self: Self) u32 {
            const ext: @Vector(16, i16) = @select(i16, self.lanes, @as(@Vector(16, i16), @splat(-1)), @as(@Vector(16, i16), @splat(0)));
            const bytes: @Vector(32, i8) = @bitCast(ext);
            return @bitCast(bytes < @as(@Vector(32, i8), @splat(0)));
        }

        /// Store sub-byte LLVM masks (2 or 4 lanes) as a full byte so
        /// SROA promotes the struct slot instead of leaving an i2/i4 stack write.
        pub inline fn wrap(lanes: @Vector(D.N, bool)) Self {
            if (!@inComptime() and comptime (native_bits or neon_bits) and (D.N == 2 or D.N == 4)) {
                comptime std.debug.assert(@sizeOf(Self) == 1 and @alignOf(Self) == 1);
                var self: Self = undefined;
                @as(*u8, @ptrCast(&self)).* = @as(@Int(.unsigned, D.N), @bitCast(lanes));
                return self;
            }
            return .{ .lanes = lanes };
        }

        pub inline fn splat(value: bool) Self {
            return wrap(@splat(value));
        }

        pub inline fn fromBits(bits: u64) Self {
            if (!@inComptime() and comptime native_bits) {
                if (comptime D.N == 2 or D.N == 4) {
                    comptime std.debug.assert(@sizeOf(Self) == 1 and @alignOf(Self) == 1);
                    var self: Self = undefined;
                    const mask_bits: u8 = (@as(u8, 1) << D.N) - 1;
                    @as(*u8, @ptrCast(&self)).* = @as(u8, @truncate(bits)) & mask_bits;
                    return self;
                }
                return .{ .lanes = @bitCast(@as(@Int(.unsigned, D.N), @truncate(bits))) };
            }
            if (!@inComptime() and comptime neon_bits) {
                if (comptime D.N == 2 or D.N == 4) {
                    comptime std.debug.assert(@sizeOf(Self) == 1 and @alignOf(Self) == 1);
                    var self: Self = undefined;
                    const mask_bits: u8 = (@as(u8, 1) << D.N) - 1;
                    @as(*u8, @ptrCast(&self)).* = @as(u8, @truncate(bits)) & mask_bits;
                    return self;
                }
                return .{ .lanes = neonFromBits(D.N, bits) };
            }
            @setEvalBranchQuota(10_000);
            var lanes: @Vector(D.N, bool) = undefined;
            inline for (0..D.N) |i| lanes[i] = bits & (@as(u64, 1) << i) != 0;
            return .{ .lanes = lanes };
        }

        /// Lane zero is the low bit. Bits beyond the descriptor width are zero.
        pub inline fn toBits(self: Self) u64 {
            if (!@inComptime() and comptime (native_bits or neon_bits))
                return @as(@Int(.unsigned, D.N), @bitCast(self.lanes));
            @setEvalBranchQuota(10_000);
            var bits: u64 = 0;
            inline for (0..D.N) |i| bits |= @as(u64, @intFromBool(self.lanes[i])) << i;
            return bits;
        }

        pub inline fn andWith(self: Self, other: Self) Self {
            return wrap(self.lanes & other.lanes);
        }

        pub inline fn orWith(self: Self, other: Self) Self {
            return wrap(self.lanes | other.lanes);
        }

        pub inline fn xorWith(self: Self, other: Self) Self {
            return wrap(self.lanes ^ other.lanes);
        }

        pub inline fn invert(self: Self) Self {
            return wrap(!self.lanes);
        }

        pub inline fn count(self: Self) usize {
            if (!@inComptime() and comptime avx2_word16_bytes)
                return @popCount(self.word16ByteBits()) >> 1;
            if (!@inComptime() and comptime sse2_psad16_count) {
                const neg: @Vector(16, i8) = @select(i8, self.lanes, @as(@Vector(16, i8), @splat(-1)), @as(@Vector(16, i8), @splat(0)));
                const ones: @Vector(16, u8) = @bitCast(@as(@Vector(16, i8), @splat(0)) -% neg);
                const sad = psadbw128(ones, @splat(0));
                return @intCast(sad[0] + sad[1]);
            }
            if (!@inComptime() and comptime native_bits)
                return @popCount(@as(@Int(.unsigned, D.N), @bitCast(self.lanes)));
            if (!@inComptime() and comptime neon_bits)
                return neonCount(D.N, self.lanes);
            return std.simd.countTrues(self.lanes);
        }

        pub inline fn first(self: Self) ?usize {
            // Avoid std.simd's ?u0 index for a single lane on Zig 0.16/LLVM.
            if (comptime D.N == 1) return if (self.lanes[0]) 0 else null;
            if (!@inComptime() and comptime avx2_word16_bytes) {
                const bits = self.word16ByteBits();
                if (bits == 0) return null;
                return ctzNonZero(u32, bits) >> 1;
            }
            if (!@inComptime() and comptime native_bits) {
                const Bits = @Int(.unsigned, D.N);
                const Wide = if (D.N <= 32) u32 else u64;
                const raw: Wide = @as(Bits, @bitCast(self.lanes));
                // Prevent LLVM from narrowing @ctz(u32) back to i4/i8 when D.N < 32,
                // which otherwise emits incb+movzbl+andl+testl instead of tzcnt+cmovb.
                const bits: Wide = if (comptime !x86_needs_bsf and D.N < 32)
                    asm (""
                        : [out] "=r" (-> u32),
                        : [in] "0" (raw),
                    )
                else
                    raw;
                if (bits == 0) return null;
                return ctzNonZero(Wide, bits);
            }
            if (!@inComptime() and comptime neon_bits)
                return neonFirst(D.N, self.lanes);
            if (std.simd.firstTrue(self.lanes)) |lane| return @intCast(lane);
            return null;
        }

        pub inline fn any(self: Self) bool {
            return @reduce(.Or, self.lanes);
        }

        pub inline fn all(self: Self) bool {
            return @reduce(.And, self.lanes);
        }

        /// Value selection evaluates both inputs; it is not short circuiting.
        pub inline fn select(self: Self, yes: D.V, no: D.V) D.V {
            return @select(D.T, self.lanes, yes, no);
        }
    };
}

/// An explicit experimental four-qword mask carrier. It is a different,
/// descriptor-scoped type: the existing Mask.lanes layout and direct mutation
/// remain unchanged. Comparison constructors retain a native vector predicate
/// until one movemask; fromBits stays scalar. Compatibility bridges cannot
/// remove costs already incurred while constructing a legacy Mask.
pub fn QwordAvx2(comptime D: type) type {
    return struct {
        const Self = @This();
        const Native = @Vector(4, i64);
        const Carrier = u32;
        /// Only bits 0..3 may be set. Use constructors to preserve this invariant.
        carrier: Carrier,

        fn requireQword() void {
            if (D.N != 4 or (D.T != u64 and D.T != i64 and D.T != f64))
                @compileError("experimental qword mask requires four u64/i64/f64 lanes");
        }

        inline fn bitsOf(native: Native) u32 {
            if (!@inComptime() and comptime @import("ops/compact_qword_x86.zig").supported(D.T, D.N)) {
                // Hardware vmovmskpd writes bits 0..3 and zero-extends bits 4..31.
                return asm ("vmovmskpd %[native], %[bits]"
                    : [bits] "=r" (-> u32),
                    : [native] "x" (native),
                );
            }
            var bits: u32 = 0;
            inline for (0..4) |i| bits |= @as(u32, @intFromBool(native[i] < 0)) << i;
            return bits;
        }

        pub inline fn fromPredicate(selected: @Vector(4, bool)) Self {
            requireQword();
            const native = @select(i64, selected, @as(Native, @splat(-1)), @as(Native, @splat(0)));
            return .{ .carrier = bitsOf(native) };
        }
        pub inline fn fromBits(bits: u64) Self {
            requireQword();
            return .{ .carrier = @as(u32, @truncate(bits)) & 15 };
        }
        pub inline fn splat(value: bool) Self {
            return fromBits(if (value) 15 else 0);
        }
        pub inline fn toBits(self: Self) u64 {
            return self.carrier;
        }
        pub inline fn fromMask(mask: D.Mask) Self {
            // Compatibility bridge, not a native-predicate performance bypass.
            return fromPredicate(mask.lanes);
        }
        pub inline fn toMask(self: Self) D.Mask {
            return D.Mask.fromBits(self.toBits());
        }
        pub inline fn eq(a: D.V, b: D.V) Self {
            return fromPredicate(a == b);
        }
        pub inline fn ne(a: D.V, b: D.V) Self {
            // Integer lanes invert after vmovmskpd (scalar xor 15) instead of
            // emitting a vector pcmpeq+vpxor; float lanes preserve IEEE NaN.
            if (comptime D.T != f64) return eq(a, b).invert();
            return fromPredicate(a != b);
        }
        pub inline fn lt(a: D.V, b: D.V) Self {
            return fromPredicate(a < b);
        }
        pub inline fn le(a: D.V, b: D.V) Self {
            if (comptime D.T == i64) return gt(a, b).invert();
            return fromPredicate(a <= b);
        }
        pub inline fn gt(a: D.V, b: D.V) Self {
            return fromPredicate(a > b);
        }
        pub inline fn ge(a: D.V, b: D.V) Self {
            if (comptime D.T == i64) return lt(a, b).invert();
            return fromPredicate(a >= b);
        }
        pub inline fn andWith(self: Self, other: Self) Self {
            return .{ .carrier = self.carrier & other.carrier };
        }
        pub inline fn orWith(self: Self, other: Self) Self {
            return .{ .carrier = self.carrier | other.carrier };
        }
        pub inline fn xorWith(self: Self, other: Self) Self {
            return .{ .carrier = self.carrier ^ other.carrier };
        }
        pub inline fn invert(self: Self) Self {
            return .{ .carrier = self.carrier ^ 15 };
        }
        pub inline fn count(self: Self) usize {
            return @popCount(self.toBits());
        }
        pub inline fn first(self: Self) ?usize {
            const bits = self.carrier;
            if (bits == 0) return null;
            return ctzNonZero(u32, bits);
        }
        pub inline fn any(self: Self) bool {
            return self.toBits() != 0;
        }
        pub inline fn all(self: Self) bool {
            return self.toBits() == 15;
        }
        pub inline fn select(self: Self, yes: D.V, no: D.V) D.V {
            const flags: @Vector(4, u32) = .{ 1, 2, 4, 8 };
            const repeated: @Vector(4, u32) = @splat(self.carrier);
            return @select(D.T, (repeated & flags) != @as(@Vector(4, u32), @splat(0)), yes, no);
        }
    };
}
