const std = @import("std");
const wide = @import("saturating_x86_wide.zig");
const int_tree = @import("int_tree_prim_x86.zig");
const wrapping_widen = @import("wrapping_widen.zig");
const saturating_x86 = @import("saturating_x86.zig");

const has_sse41 = int_tree.has_sse41;
const has_avx2 = int_tree.has_avx2;

const U8x16 = int_tree.U8x16;
const I8x16 = int_tree.I8x16;
const U16x8 = int_tree.U16x8;
const I16x8 = int_tree.I16x8;
const U32x4 = int_tree.U32x4;
const I32x4 = int_tree.I32x4;
const U64x2 = int_tree.U64x2;
const I64x2 = int_tree.I64x2;

const U8x32 = int_tree.U8x32;
const U16x16 = int_tree.U16x16;
const U32x8 = int_tree.U32x8;
const I32x8 = int_tree.I32x8;
const U64x4 = int_tree.U64x4;
const I64x4 = int_tree.I64x4;

const loadV = wide.loadV;
const loadMask16 = wide.loadMask16;
const readU32 = int_tree.readU32;
const readU64 = int_tree.readU64;
const packuswb128 = int_tree.packuswb128;
const packuswb256 = int_tree.packuswb256;
const packssdw128 = int_tree.packssdw128;
const psadBw128 = int_tree.psadBw128;
const psadBw256 = int_tree.psadBw256;
const shiftRightBytes128 = int_tree.shiftRightBytes128;
const shiftRightBytes256 = int_tree.shiftRightBytes256;
const addSatI64 = int_tree.addSatI64;

pub fn supported(comptime T: type, comptime Acc: type) bool {
    return int_tree.supported(T, Acc);
}

pub inline fn sumOrdered(comptime T: type, comptime Acc: type, src: []const T) Acc {
    comptime std.debug.assert(supported(T, Acc));
    if (comptime @typeInfo(T).int.signedness == .unsigned) {
        const UAcc = @Int(.unsigned, @bitSizeOf(Acc));
        return @intCast(@min(saturating_x86.sum(T, UAcc, src), @as(UAcc, std.math.maxInt(Acc))));
    }
    if (comptime T != Acc) {
        const safe_len = comptime int_tree.maxSafeWideningLen(T, Acc);
        if (src.len <= safe_len) return wrapping_widen.sum(T, Acc, src);
        return sumOrderedWideningLong(T, Acc, src);
    }
    return switch (T) {
        i8, i16 => sumOrderedNarrow(T, src),
        i32 => if (has_avx2 and src.len >= 32) sumOrderedNarrow(i32, src) else sumOrderedI32ShortOrBase(src),
        i64 => sumOrderedI64(src),
        else => unreachable,
    };
}

// ============================================================================
// Deinterleave Primitives & Associative Clamping Transfer Monoid
// ============================================================================

inline fn packusdw128(a: I32x4, b: I32x4) U16x8 {
    return @extern(*const fn (I32x4, I32x4) callconv(.c) U16x8, .{ .name = "llvm.x86.sse41.packusdw" })(a, b);
}

inline fn packusdw256(a: I32x8, b: I32x8) U16x16 {
    return @extern(*const fn (I32x8, I32x8) callconv(.c) U16x16, .{ .name = "llvm.x86.avx2.packusdw" })(a, b);
}

inline fn deinterleave128(comptime U: type, a: @Vector(16 / @sizeOf(U), U), b: @Vector(16 / @sizeOf(U), U)) struct {
    even: @Vector(16 / @sizeOf(U), U),
    odd: @Vector(16 / @sizeOf(U), U),
} {
    if (comptime U == u8) {
        if (comptime int_tree.has_neon) {
            return .{
                .even = @shuffle(u8, a, b, [16]i32{ 0, 2, 4, 6, 8, 10, 12, 14, -1, -3, -5, -7, -9, -11, -13, -15 }),
                .odd = @shuffle(u8, a, b, [16]i32{ 1, 3, 5, 7, 9, 11, 13, 15, -2, -4, -6, -8, -10, -12, -14, -16 }),
            };
        }
        const mask: U16x8 = @splat(0x00FF);
        const ua: U16x8 = @bitCast(a);
        const ub: U16x8 = @bitCast(b);
        return .{
            .even = packuswb128(@bitCast(ua & mask), @bitCast(ub & mask)),
            .odd = packuswb128(@bitCast(ua >> @splat(8)), @bitCast(ub >> @splat(8))),
        };
    }
    if (comptime U == u16) {
        if (comptime int_tree.has_neon) {
            return .{
                .even = @shuffle(u16, a, b, [8]i32{ 0, 2, 4, 6, -1, -3, -5, -7 }),
                .odd = @shuffle(u16, a, b, [8]i32{ 1, 3, 5, 7, -2, -4, -6, -8 }),
            };
        }
        if (comptime has_sse41) {
            const mask: U32x4 = @splat(0x0000_FFFF);
            const ua: U32x4 = @bitCast(a);
            const ub: U32x4 = @bitCast(b);
            return .{
                .even = packusdw128(@bitCast(ua & mask), @bitCast(ub & mask)),
                .odd = packusdw128(@bitCast(ua >> @splat(16)), @bitCast(ub >> @splat(16))),
            };
        } else {
            const sa: I32x4 = @bitCast(a);
            const sb: I32x4 = @bitCast(b);
            return .{
                .even = @bitCast(packssdw128((sa << @splat(16)) >> @splat(16), (sb << @splat(16)) >> @splat(16))),
                .odd = @bitCast(packssdw128(sa >> @splat(16), sb >> @splat(16))),
            };
        }
    }
    if (comptime U == u32) {
        return .{
            .even = @shuffle(u32, a, b, [4]i32{ 0, 2, -1, -3 }),
            .odd = @shuffle(u32, a, b, [4]i32{ 1, 3, -2, -4 }),
        };
    }
    unreachable;
}

inline fn deinterleave256(comptime U: type, a: @Vector(32 / @sizeOf(U), U), b: @Vector(32 / @sizeOf(U), U)) struct {
    even: @Vector(32 / @sizeOf(U), U),
    odd: @Vector(32 / @sizeOf(U), U),
} {
    if (comptime U == u8) {
        const mask: U16x16 = @splat(0x00FF);
        const ua: U16x16 = @bitCast(a);
        const ub: U16x16 = @bitCast(b);
        return .{
            .even = packuswb256(@bitCast(ua & mask), @bitCast(ub & mask)),
            .odd = packuswb256(@bitCast(ua >> @splat(8)), @bitCast(ub >> @splat(8))),
        };
    }
    if (comptime U == u16) {
        const mask: U32x8 = @splat(0x0000_FFFF);
        const ua: U32x8 = @bitCast(a);
        const ub: U32x8 = @bitCast(b);
        return .{
            .even = packusdw256(@bitCast(ua & mask), @bitCast(ub & mask)),
            .odd = packusdw256(@bitCast(ua >> @splat(16)), @bitCast(ub >> @splat(16))),
        };
    }
    if (comptime U == u32) {
        return .{
            .even = @shuffle(u32, a, b, [8]i32{ 0, 2, -1, -3, 4, 6, -5, -7 }),
            .odd = @shuffle(u32, a, b, [8]i32{ 1, 3, -2, -4, 5, 7, -6, -8 }),
        };
    }
    unreachable;
}

fn Transfer(comptime U: type, comptime W: usize) type {
    return struct {
        const V = @Vector(W, U);
        const T = @Int(.signed, @bitSizeOf(U));
        const SignedV = @Vector(W, T);
        y0: V,
        lo: V,
        hi: V,

        const Self = @This();
        pub const sign_bit: U = @as(U, 1) << (@bitSizeOf(U) - 1);

        pub inline fn fromSigned(v: SignedV) Self {
            const bias: V = @splat(sign_bit);
            const u: V = @as(V, @bitCast(v)) ^ bias;
            const lo = u -| bias;
            const y0 = bias -| u;
            return .{ .y0 = y0, .lo = lo, .hi = ~y0 };
        }

        pub inline fn pairLeaves(v0: SignedV, v1: SignedV) Self {
            const bias: V = @splat(sign_bit);
            const d = if (comptime W * @sizeOf(U) == 32)
                deinterleave256(U, @as(V, @bitCast(v0)) ^ bias, @as(V, @bitCast(v1)) ^ bias)
            else
                deinterleave128(U, @as(V, @bitCast(v0)) ^ bias, @as(V, @bitCast(v1)) ^ bias);
            const lo_1 = d.even -| bias;
            const y0_1 = bias -| d.even;
            const lo_2 = d.odd -| bias;
            const y0_2 = bias -| d.odd;
            return .{
                .y0 = y0_1 +| (y0_2 -| lo_1),
                .lo = (lo_1 +| lo_2) -| y0_2,
                .hi = (~y0_1 +| lo_2) -| y0_2,
            };
        }

        pub inline fn compose(t1: Self, t2: Self) Self {
            return .{
                .y0 = t1.y0 +| (t2.y0 -| t1.lo),
                .lo = @min(t2.lo +| (t1.lo -| t2.y0), t2.hi),
                .hi = @min(t2.lo +| (t1.hi -| t2.y0), t2.hi),
            };
        }

        pub inline fn pairCompose(a: Self, b: Self) Self {
            const y0 = if (comptime W * @sizeOf(U) == 32) deinterleave256(U, a.y0, b.y0) else deinterleave128(U, a.y0, b.y0);
            const lo = if (comptime W * @sizeOf(U) == 32) deinterleave256(U, a.lo, b.lo) else deinterleave128(U, a.lo, b.lo);
            const hi = if (comptime W * @sizeOf(U) == 32) deinterleave256(U, a.hi, b.hi) else deinterleave128(U, a.hi, b.hi);
            return compose(
                .{ .y0 = y0.even, .lo = lo.even, .hi = hi.even },
                .{ .y0 = y0.odd, .lo = lo.odd, .hi = hi.odd },
            );
        }

        pub inline fn shiftRight(self: Self, comptime byte_shift: usize) Self {
            if (comptime W * @sizeOf(U) == 32) {
                return .{
                    .y0 = shiftRightBytes256(V, self.y0, byte_shift),
                    .lo = shiftRightBytes256(V, self.lo, byte_shift),
                    .hi = shiftRightBytes256(V, self.hi, byte_shift),
                };
            }
            return .{
                .y0 = shiftRightBytes128(V, self.y0, byte_shift),
                .lo = shiftRightBytes128(V, self.lo, byte_shift),
                .hi = shiftRightBytes128(V, self.hi, byte_shift),
            };
        }

        pub inline fn split256(self: Self) struct { lo: Transfer(U, W / 2), hi: Transfer(U, W / 2) } {
            const H = W / 2;
            const lo_mask = comptime blk: {
                var m: [H]i32 = undefined;
                for (0..H) |i| m[i] = @intCast(i);
                break :blk m;
            };
            const hi_mask = comptime blk: {
                var m: [H]i32 = undefined;
                for (0..H) |i| m[i] = @intCast(H + i);
                break :blk m;
            };
            return .{
                .lo = .{
                    .y0 = @shuffle(U, self.y0, undefined, lo_mask),
                    .lo = @shuffle(U, self.lo, undefined, lo_mask),
                    .hi = @shuffle(U, self.hi, undefined, lo_mask),
                },
                .hi = .{
                    .y0 = @shuffle(U, self.y0, undefined, hi_mask),
                    .lo = @shuffle(U, self.lo, undefined, hi_mask),
                    .hi = @shuffle(U, self.hi, undefined, hi_mask),
                },
            };
        }

        pub inline fn reduce128(self: Self) Self {
            var t = self;
            comptime var s: usize = @sizeOf(U);
            inline while (s <= 8) : (s *= 2) t = compose(t, t.shiftRight(s));
            return t;
        }

        pub inline fn applyVec(self: Self, vy: V) V {
            return @min(self.lo +| (vy -| self.y0), self.hi);
        }
    };
}

// ============================================================================
// Unified Ordered Saturating Sum for i8 / i16 / i32
// ============================================================================

inline fn sumOrderedShort(comptime T: type, ptr: [*]const T, len: usize) T {
    const U = @Int(.unsigned, @bitSizeOf(T));
    const N128 = 16 / @sizeOf(T);
    const T128 = Transfer(U, N128);
    const p: [*]const u8 = @ptrCast(ptr);

    if (comptime T == i8) {
        if (len >= 8) {
            const lo8 = readU64(p);
            const shift: u6 = @intCast(((16 - len) & 7) * 8);
            const hi8: u64 = if (len == 8) 0 else readU64(p + len - 8) >> shift;
            const v: I8x16 = @bitCast(U64x2{ lo8, hi8 });
            const vy = T128.fromSigned(v).reduce128().applyVec(@splat(T128.sign_bit));
            return @bitCast(vy[0] ^ T128.sign_bit);
        }
        if (len >= 4) {
            const lo4 = readU32(p);
            const shift: u5 = @intCast(((8 - len) & 3) * 8);
            const hi4: u32 = if (len == 4) 0 else readU32(p + len - 4) >> shift;
            const v: I8x16 = @bitCast(@Vector(4, u32){ lo4, hi4, 0, 0 });
            var t = T128.fromSigned(v);
            t = T128.compose(t, t.shiftRight(1));
            t = T128.compose(t, t.shiftRight(2));
            t = T128.compose(t, t.shiftRight(4));
            const vy = t.applyVec(@splat(T128.sign_bit));
            return @bitCast(vy[0] ^ T128.sign_bit);
        }
    } else if (comptime T == i16) {
        if (len >= 4) {
            const lo4 = readU64(p);
            const shift: u6 = @intCast(((8 - len) & 3) * 16);
            const hi4: u64 = if (len == 4) 0 else readU64(p + (len - 4) * 2) >> shift;
            const v: I16x8 = @bitCast(U64x2{ lo4, hi4 });
            const vy = T128.fromSigned(v).reduce128().applyVec(@splat(T128.sign_bit));
            return @bitCast(vy[0] ^ T128.sign_bit);
        }
    }
    if (len == 0) return 0;
    if (len == 1) return ptr[0];
    const s01 = ptr[0] +| ptr[1];
    return if (len == 3) s01 +| ptr[2] else s01;
}

fn sumOrderedNarrow(comptime T: type, src: []const T) T {
    const len = src.len;
    const ptr = src.ptr;
    const U = @Int(.unsigned, @bitSizeOf(T));
    const N128 = 16 / @sizeOf(T);
    const N256 = 32 / @sizeOf(T);
    const T128 = Transfer(U, N128);
    const T256 = Transfer(U, N256);

    if (len < N128) return sumOrderedShort(T, ptr, len);
    var vy: T128.V = @splat(T128.sign_bit);
    var offset: usize = 0;

    if (comptime has_avx2) {
        while (len - offset >= 4 * N256) : (offset += 4 * N256) {
            const p01 = T256.pairLeaves(loadV(T256.SignedV, ptr + offset), loadV(T256.SignedV, ptr + offset + N256));
            const p23 = T256.pairLeaves(loadV(T256.SignedV, ptr + offset + 2 * N256), loadV(T256.SignedV, ptr + offset + 3 * N256));
            var q = T256.pairCompose(p01, p23);
            comptime var s: usize = @sizeOf(U);
            inline while (s < 4) : (s *= 2) q = T256.compose(q, q.shiftRight(s));
            const sp = q.split256();
            var r = T128.compose(sp.lo, sp.hi);
            r = T128.compose(r, r.shiftRight(4));
            r = T128.compose(r, r.shiftRight(8));
            vy = r.applyVec(vy);
        }
        while (len - offset >= N256) : (offset += N256) {
            var t = T256.fromSigned(loadV(T256.SignedV, ptr + offset));
            comptime var s: usize = @sizeOf(U);
            inline while (s <= 8) : (s *= 2) t = T256.compose(t, t.shiftRight(s));
            const sp = t.split256();
            vy = T128.compose(sp.lo, sp.hi).applyVec(vy);
        }
    } else {
        while (len - offset >= 4 * N128) : (offset += 4 * N128) {
            const p01 = T128.pairLeaves(loadV(T128.SignedV, ptr + offset), loadV(T128.SignedV, ptr + offset + N128));
            const p23 = T128.pairLeaves(loadV(T128.SignedV, ptr + offset + 2 * N128), loadV(T128.SignedV, ptr + offset + 3 * N128));
            vy = T128.pairCompose(p01, p23).reduce128().applyVec(vy);
        }
    }
    while (len - offset >= N128) : (offset += N128) {
        vy = T128.fromSigned(loadV(T128.SignedV, ptr + offset)).reduce128().applyVec(vy);
    }
    const rem = len - offset;
    if (rem != 0) {
        const tail: T128.SignedV = @bitCast(loadV(T128.V, @ptrCast(ptr + len - N128)) & loadMask16(T128.V, rem * @sizeOf(T)));
        vy = T128.fromSigned(tail).reduce128().applyVec(vy);
    }
    return @bitCast(vy[0] ^ T128.sign_bit);
}

// ============================================================================
// i32 (Short / Baseline) & i64 Ordered Saturating Sum
// ============================================================================

inline fn addSatI32(acc: i32, x: i32) i32 {
    const max_i32: u32 = 0x7fff_ffff;
    const rail: i32 = @bitCast(max_i32 +% (@as(u32, @bitCast(x)) >> 31));
    const ov = @addWithOverflow(acc, x);
    return if (ov[1] != 0) rail else ov[0];
}

fn sumOrderedI32ShortOrBase(src: []const i32) i32 {
    var acc: i32 = 0;
    var i: usize = 0;
    while (src.len - i >= 4) : (i += 4) {
        acc = addSatI32(acc, src[i]);
        acc = addSatI32(acc, src[i + 1]);
        acc = addSatI32(acc, src[i + 2]);
        acc = addSatI32(acc, src[i + 3]);
    }
    while (i < src.len) : (i += 1) acc = addSatI32(acc, src[i]);
    return acc;
}

fn sumOrderedI64(src: []const i64) i64 {
    const len = src.len;
    const ptr = src.ptr;
    var acc: i64 = 0;
    var offset: usize = 0;
    const W = if (has_avx2) 4 else 2;
    const step = 4 * W;
    const U64V = @Vector(W, u64);
    const I64V = @Vector(W, i64);
    const v_bias: U64V = @splat(@as(u64, 1) << 58);
    const v_mask: U64V = @splat(~((@as(u64, 1) << 59) - 1));
    const acc_bias: u64 = @as(u64, 1) << 62;
    const acc_limit: u64 = @as(u64, 1) << 63;

    while (len - offset >= step) : (offset += step) {
        const v0 = loadV(I64V, ptr + offset);
        const v1 = loadV(I64V, ptr + offset + W);
        const v2 = loadV(I64V, ptr + offset + 2 * W);
        const v3 = loadV(I64V, ptr + offset + 3 * W);
        const b0 = @as(U64V, @bitCast(v0)) +% v_bias;
        const b1 = @as(U64V, @bitCast(v1)) +% v_bias;
        const b2 = @as(U64V, @bitCast(v2)) +% v_bias;
        const b3 = @as(U64V, @bitCast(v3)) +% v_bias;
        const oor = ((b0 | b1) | (b2 | b3)) & v_mask;
        if ((@as(u64, @bitCast(acc)) +% acc_bias) < acc_limit and @reduce(.Or, oor) == 0) {
            acc += @reduce(.Add, (v0 +% v1) +% (v2 +% v3));
        } else {
            inline for (0..step) |k| acc = addSatI64(acc, ptr[offset + k]);
        }
    }
    while (offset < len) : (offset += 1) acc = addSatI64(acc, ptr[offset]);
    return acc;
}

// ============================================================================
// Signed Widening Ordered Saturating Sum (for src.len > maxSafeWideningLen)
// ============================================================================

inline fn reduce32I8ToI16(ptr: [*]const i8) i16 {
    if (comptime has_avx2) {
        const zero: U8x32 = @splat(0);
        const bias: U8x32 = @splat(0x80);
        const s = psadBw256(zero, loadV(U8x32, @ptrCast(ptr)) ^ bias);
        const total_u16: u16 = @truncate(@reduce(.Add, s));
        return @bitCast(total_u16 -% (32 * 128));
    } else {
        const zero: U8x16 = @splat(0);
        const bias: U8x16 = @splat(0x80);
        const s = psadBw128(zero, loadV(U8x16, @ptrCast(ptr)) ^ bias) +%
            psadBw128(zero, loadV(U8x16, @ptrCast(ptr + 16)) ^ bias);
        const total_u16: u16 = @truncate(s[0] +% s[1]);
        return @bitCast(total_u16 -% (32 * 128));
    }
}

noinline fn sumOrderedWideningLong(comptime T: type, comptime Acc: type, src: []const T) Acc {
    if (comptime T == i8 and Acc == i16) {
        var acc: i16 = int_tree.reduce128I8ToI16(src.ptr);
        var offset: usize = 128;
        while (src.len - offset >= 128) {
            if (acc >= -16384 and acc <= 16383) {
                acc += int_tree.reduce128I8ToI16(src.ptr + offset);
                offset += 128;
            } else {
                if (acc >= -28672 and acc <= 28671) acc += reduce32I8ToI16(src.ptr + offset) else for (src[offset..][0..32]) |x| acc +|= x;
                offset += 32;
            }
        }
        while (src.len - offset >= 32) : (offset += 32) {
            if (acc >= -28672 and acc <= 28671) {
                acc += reduce32I8ToI16(src.ptr + offset);
            } else {
                for (src[offset..][0..32]) |x| acc +|= x;
            }
        }
        const rem = src.len - offset;
        if (rem != 0) {
            if (acc >= -28800 and acc <= 28799) {
                acc += wrapping_widen.sum(i8, i16, src[offset..]);
            } else {
                for (src[offset..]) |x| acc +|= x;
            }
        }
        return acc;
    }

    const chunk_len: usize = comptime switch (T) {
        i8 => if (Acc == i32) (1 << 23) else (1 << 47),
        i16 => if (Acc == i32) 32768 else (1 << 47),
        i32 => (1 << 31),
        else => unreachable,
    };
    const max_excursion: Acc = @intCast(chunk_len * (@as(usize, 1) << (@bitSizeOf(T) - 1)));
    const hi_safe: Acc = std.math.maxInt(Acc) - max_excursion;
    const lo_safe: Acc = std.math.minInt(Acc) + max_excursion;

    var acc: Acc = wrapping_widen.sum(T, Acc, src[0..chunk_len]);
    var offset: usize = chunk_len;
    while (src.len - offset >= chunk_len) {
        if (acc >= lo_safe and acc <= hi_safe) {
            acc += wrapping_widen.sum(T, Acc, src[offset..][0..chunk_len]);
            offset += chunk_len;
        } else {
            for (src[offset..][0..chunk_len]) |x| acc +|= x;
            offset += chunk_len;
        }
    }
    const rem = src.len - offset;
    if (rem != 0) {
        if (acc >= lo_safe and acc <= hi_safe) {
            acc += wrapping_widen.sum(T, Acc, src[offset..]);
        } else {
            for (src[offset..]) |x| acc +|= x;
        }
    }
    return acc;
}
