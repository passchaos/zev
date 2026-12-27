const std = @import("std");
const builtin = @import("builtin");
const blocks = @import("../block.zig");
const tail_x86 = if (builtin.cpu.arch == .aarch64) @import("../ops/tail_aarch64.zig") else @import("../ops/tail_x86.zig");

pub const has_neon = builtin.cpu.arch == .aarch64 and builtin.cpu.arch.endian() == .little and
    builtin.zig_backend == .stage2_llvm and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
pub const is_x86 = (builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse2)) or has_neon;
const has_sse41 = (builtin.cpu.arch == .x86_64 and is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_1)) or has_neon;
const has_avx2 = builtin.cpu.arch == .x86_64 and is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

// ---------------------------------------------------------------------------
// x86-64 Intrinsics & Shared Vector Types
// ---------------------------------------------------------------------------

const U8x16 = @Vector(16, u8);
const U16x8 = @Vector(8, u16);
const I16x8 = @Vector(8, i16);
const I32x4 = @Vector(4, i32);
const I64x2 = @Vector(2, i64);
const U64x2 = @Vector(2, u64);

const U8x32 = @Vector(32, u8);
const U16x16 = @Vector(16, u16);
const I16x16 = @Vector(16, i16);
const I32x8 = @Vector(8, i32);
const I64x4 = @Vector(4, i64);
const U64x4 = @Vector(4, u64);

inline fn pmaddWd128(a: I16x8, b: I16x8) I32x4 {
    if (comptime has_neon) {
        const even: @Vector(4, i32) = @shuffle(i16, a, undefined, [4]i32{ 0, 2, 4, 6 });
        const odd: @Vector(4, i32) = @shuffle(i16, a, undefined, [4]i32{ 1, 3, 5, 7 });
        return even +% odd;
    }
    return @extern(*const fn (I16x8, I16x8) callconv(.c) I32x4, .{ .name = "llvm.x86.sse2.pmadd.wd" })(a, b);
}

inline fn pmaddWd256(a: I16x16, b: I16x16) I32x8 {
    return @extern(*const fn (I16x16, I16x16) callconv(.c) I32x8, .{ .name = "llvm.x86.avx2.pmadd.wd" })(a, b);
}

inline fn readU64(ptr: [*]const u8) u64 {
    return @as(*align(1) const u64, @ptrCast(ptr)).*;
}

// ---------------------------------------------------------------------------
// 16-bit -> 32/64-bit sums on x86-64 (AVX2 & SSE2)
// ---------------------------------------------------------------------------

inline fn toBiasedI16x8(comptime T: type, v: @Vector(8, T)) I16x8 {
    if (comptime T == u16) {
        return @bitCast(v ^ @as(U16x8, @splat(0x8000)));
    }
    return v;
}

inline fn toBiasedI16x16(comptime T: type, v: @Vector(16, T)) I16x16 {
    if (comptime T == u16) {
        return @bitCast(v ^ @as(U16x16, @splat(0x8000)));
    }
    return v;
}

inline fn widen16Sse2(comptime T: type, v: @Vector(8, T)) I32x4 {
    return pmaddWd128(toBiasedI16x8(T, v), @splat(1));
}

inline fn widen16Sse2Masked(comptime T: type, raw: @Vector(8, T), rem: usize) I32x4 {
    const b: U8x16 = @bitCast(toBiasedI16x8(T, raw));
    const masked: I16x8 = @bitCast(b & ~tail_x86.activeBytes(16, (8 - rem) * 2));
    return pmaddWd128(masked, @splat(1));
}

inline fn widen16Avx2(comptime T: type, v: @Vector(16, T)) I32x8 {
    return pmaddWd256(toBiasedI16x16(T, v), @splat(1));
}

inline fn widen16Avx2Masked(comptime T: type, raw: @Vector(16, T), rem: usize) I32x8 {
    const b: U8x32 = @bitCast(toBiasedI16x16(T, raw));
    const masked: I16x16 = @bitCast(b & ~tail_x86.activeBytes(32, (16 - rem) * 2));
    return pmaddWd256(masked, @splat(1));
}

// Zero-loop short path for 0..7 16-bit elements.
inline fn sum16Under8(comptime T: type, src: []const T) u64 {
    const len = src.len;
    if (len >= 4) {
        const p: [*]const u8 = @ptrCast(src.ptr);
        const raw: @Vector(8, T) = @bitCast(U64x2{ readU64(p + (len - 4) * 2), readU64(p) });
        return finish16(T, @reduce(.Add, widen16Sse2Masked(T, raw, len)), len);
    }
    if (len == 0) return 0;
    const W = if (T == u16) u32 else i32;
    const e0: W = src[0];
    const e1: W = if (len >= 2) src[len >> 1] else 0;
    const e2: W = if (len >= 3) src[len - 1] else 0;
    const s = e0 +% e1 +% e2;
    return @bitCast(@as(if (T == u16) u64 else i64, s));
}

inline fn finish16(comptime T: type, total_i32: i32, len: usize) u64 {
    const total_u64: u64 = @bitCast(@as(i64, total_i32));
    return if (T == u16) total_u64 +% (@as(u64, len) << 15) else total_u64;
}

inline fn sum16Range8To16(comptime T: type, src: []const T) u64 {
    const D8 = blocks.Block(T, .{ .fixed = 8 });
    const s0 = widen16Sse2(T, D8.load(src[0..8]));
    const s1 = widen16Sse2Masked(T, D8.load(src[src.len - 8 ..]), src.len - 8);
    return finish16(T, @reduce(.Add, s0 +% s1), src.len);
}

pub fn sum16U64(comptime T: type, src: []const T) align(64) u64 {
    if (src.len <= 16) {
        var r = if (src.len < 8) sum16Under8(T, src) else sum16Range8To16(T, src);
        asm volatile (""
            : [r] "+r" (r),
        );
        return r;
    }
    if (src.len > 65536) {
        @branchHint(.cold);
        return @call(.never_inline, sum16WideHuge, .{ T, src });
    }
    const total_i32: i32 = if (comptime has_avx2) blk: {
        const D16 = blocks.Block(T, .{ .fixed = 16 });
        if (src.len <= 32) {
            const s0 = widen16Avx2(T, D16.load(src[0..16]));
            const s1 = widen16Avx2Masked(T, D16.load(src[src.len - 16 ..]), src.len - 16);
            break :blk @reduce(.Add, s0 +% s1);
        }
        var a0 = widen16Avx2(T, D16.load(src[0..16]));
        var a1 = widen16Avx2(T, D16.load(src[16..32]));
        var combined: I32x8 = undefined;
        if (src.len >= 64) {
            var a2 = widen16Avx2(T, D16.load(src[32..48]));
            var a3 = widen16Avx2(T, D16.load(src[48..64]));
            if (src.len > 64) {
                var offset: usize = 64;
                const bulk_end = src.len & ~@as(usize, 63);
                while (offset < bulk_end) : (offset += 64) {
                    a0 +%= widen16Avx2(T, D16.load(src[offset..]));
                    a1 +%= widen16Avx2(T, D16.load(src[offset + 16 ..]));
                    a2 +%= widen16Avx2(T, D16.load(src[offset + 32 ..]));
                    a3 +%= widen16Avx2(T, D16.load(src[offset + 48 ..]));
                }
                if ((src.len & 63) != 0) {
                    if ((src.len & 32) != 0) {
                        a0 +%= widen16Avx2(T, D16.load(src[offset..]));
                        a1 +%= widen16Avx2(T, D16.load(src[offset + 16 ..]));
                        offset += 32;
                    }
                    if ((src.len & 16) != 0) {
                        a2 +%= widen16Avx2(T, D16.load(src[offset..]));
                    }
                    const rem = src.len & 15;
                    if (rem != 0) {
                        a3 +%= widen16Avx2Masked(T, D16.load(src[src.len - 16 ..]), rem);
                    }
                }
            }
            combined = (a0 +% a1) +% (a2 +% a3);
        } else {
            if ((src.len & 16) != 0) {
                a0 +%= widen16Avx2(T, D16.load(src[32..48]));
            }
            const rem = src.len & 15;
            if (rem != 0) {
                a1 +%= widen16Avx2Masked(T, D16.load(src[src.len - 16 ..]), rem);
            }
            combined = a0 +% a1;
        }
        break :blk @reduce(.Add, combined);
    } else blk: {
        const D8 = blocks.Block(T, .{ .fixed = 8 });
        var a0 = widen16Sse2(T, D8.load(src[0..8]));
        var a1 = widen16Sse2(T, D8.load(src[8..16]));
        var combined: I32x4 = undefined;
        if (src.len >= 32) {
            var a2 = widen16Sse2(T, D8.load(src[16..24]));
            var a3 = widen16Sse2(T, D8.load(src[24..32]));
            if (src.len > 32) {
                var offset: usize = 32;
                const bulk_end = src.len & ~@as(usize, 31);
                while (offset < bulk_end) {
                    a0 +%= widen16Sse2(T, D8.load(src[offset..]));
                    a1 +%= widen16Sse2(T, D8.load(src[offset + 8 ..]));
                    a2 +%= widen16Sse2(T, D8.load(src[offset + 16 ..]));
                    a3 +%= widen16Sse2(T, D8.load(src[offset + 24 ..]));
                    offset += 32;
                    asm volatile (""
                        : [off] "+r" (offset),
                    );
                }
                if ((src.len & 31) != 0) {
                    if ((src.len & 16) != 0) {
                        a0 +%= widen16Sse2(T, D8.load(src[offset..]));
                        a1 +%= widen16Sse2(T, D8.load(src[offset + 8 ..]));
                        offset += 16;
                    }
                    if ((src.len & 8) != 0) {
                        a2 +%= widen16Sse2(T, D8.load(src[offset..]));
                    }
                    const rem = src.len & 7;
                    if (rem != 0) {
                        a3 +%= widen16Sse2Masked(T, D8.load(src[src.len - 8 ..]), rem);
                    }
                }
            }
            combined = (a0 +% a1) +% (a2 +% a3);
        } else {
            if ((src.len & 8) != 0) {
                a0 +%= widen16Sse2(T, D8.load(src[16..24]));
            }
            const rem = src.len & 7;
            if (rem != 0) {
                a1 +%= widen16Sse2Masked(T, D8.load(src[src.len - 8 ..]), rem);
            }
            combined = a0 +% a1;
        }
        break :blk @reduce(.Add, combined);
    };
    return finish16(T, total_i32, src.len);
}

fn sum16WideHuge(comptime T: type, src: []const T) u64 {
    var total: u64 = 0;
    var offset: usize = 0;
    while (offset < src.len) {
        const n: usize = @min(src.len - offset, 65536);
        total +%= @call(.never_inline, sum16U64, .{ T, src[offset..][0..n] });
        offset += n;
    }
    return total;
}

// ---------------------------------------------------------------------------
// 32-bit -> 64-bit sums on x86-64 (AVX2, SSE4.1, SSE2)
// ---------------------------------------------------------------------------

inline fn loadBiasedD4(comptime T: type, raw: @Vector(4, T)) U64x2 {
    const q: U64x2 = @bitCast(raw);
    return if (T == i32) q ^ @as(U64x2, @splat(0x8000_0000_8000_0000)) else q;
}

inline fn loadBiasedD4Masked(comptime T: type, raw: @Vector(4, T), rem: usize) U64x2 {
    const b: U8x16 = @bitCast(loadBiasedD4(T, raw));
    return @bitCast(b & ~tail_x86.activeBytes(16, (4 - rem) * 4));
}

inline fn loadBiasedD8(comptime T: type, raw: @Vector(8, T)) U64x4 {
    const q: U64x4 = @bitCast(raw);
    return if (T == i32) q ^ @as(U64x4, @splat(0x8000_0000_8000_0000)) else q;
}

inline fn loadBiasedD8Masked(comptime T: type, raw: @Vector(8, T), rem: usize) U64x4 {
    const b: U8x32 = @bitCast(loadBiasedD8(T, raw));
    return @bitCast(b & ~tail_x86.activeBytes(32, (8 - rem) * 4));
}

inline fn finish32To64(comptime T: type, total: u64, len: usize) u64 {
    return if (T == i32) total -% (@as(u64, len) << 31) else total;
}

inline fn sum32Under4(comptime T: type, src: []const T) u64 {
    if (src.len == 0) return 0;
    const ext = struct {
        inline fn get(v: T) u64 {
            return if (T == i32) @bitCast(@as(i64, v)) else v;
        }
    }.get;
    const e0 = ext(src[0]);
    const e1 = if (src.len >= 2) ext(src[src.len >> 1]) else 0;
    const e2 = if (src.len >= 3) ext(src[src.len - 1]) else 0;
    return e0 +% e1 +% e2;
}

inline fn sum32Range4To8Sse2(comptime T: type, src: []const T) u64 {
    const D4 = blocks.Block(T, .{ .fixed = 4 });
    const mask: U64x2 = @splat(0x0000_0000_FFFF_FFFF);
    const q0 = loadBiasedD4(T, D4.load(src[0..4]));
    const q1 = loadBiasedD4Masked(T, D4.load(src[src.len - 4 ..]), src.len - 4);
    const s = ((q0 & mask) +% (q0 >> @splat(32))) +% ((q1 & mask) +% (q1 >> @splat(32)));
    return finish32To64(T, s[0] +% s[1], src.len);
}

inline fn widen32Sse41(comptime T: type, v: @Vector(2, T)) U64x2 {
    return if (T == i32) @bitCast(@as(I64x2, v)) else @as(U64x2, v);
}

inline fn widen32Avx2(comptime T: type, v: @Vector(4, T)) U64x4 {
    return if (T == i32) @bitCast(@as(I64x4, v)) else @as(U64x4, v);
}

inline fn widen32Avx2Masked(comptime T: type, raw: @Vector(4, T), rem: usize) U64x4 {
    const masked: @Vector(4, T) = @bitCast(@as(U8x16, @bitCast(raw)) & ~tail_x86.activeBytes(16, (4 - rem) * 4));
    return widen32Avx2(T, masked);
}

pub noinline fn sum32To64X86(comptime T: type, src: []const T) align(64) u64 {
    if (src.len <= 8) {
        if (src.len < 4) return sum32Under4(T, src);
        var r = if (comptime has_avx2) blk: {
            const D4 = blocks.Block(T, .{ .fixed = 4 });
            const s = widen32Avx2(T, D4.load(src[0..4])) +% widen32Avx2Masked(T, D4.load(src[src.len - 4 ..]), src.len - 4);
            break :blk @reduce(.Add, s);
        } else sum32Range4To8Sse2(T, src);
        asm volatile (""
            : [r] "+r" (r),
        );
        return r;
    }
    if (comptime has_avx2) {
        const D4 = blocks.Block(T, .{ .fixed = 4 });
        const D8 = blocks.Block(T, .{ .fixed = 8 });
        const mask: U64x4 = @splat(0x0000_0000_FFFF_FFFF);
        if (src.len <= 16) {
            if (comptime T == i32) {
                const s0 = widen32Avx2(i32, D4.load(src[0..4])) +% widen32Avx2(i32, D4.load(src[4..8]));
                const tail8: @Vector(8, i32) = @bitCast(@as(U8x32, @bitCast(D8.load(src[src.len - 8 ..]))) & ~tail_x86.activeBytes(32, (16 - src.len) * 4));
                const lo4: @Vector(4, i32) = @shuffle(i32, tail8, undefined, [4]i32{ 0, 1, 2, 3 });
                const hi4: @Vector(4, i32) = @shuffle(i32, tail8, undefined, [4]i32{ 4, 5, 6, 7 });
                const s1 = widen32Avx2(i32, lo4) +% widen32Avx2(i32, hi4);
                return @reduce(.Add, s0 +% s1);
            }
            const q0 = loadBiasedD8(u32, D8.load(src[0..8]));
            const q1 = loadBiasedD8Masked(u32, D8.load(src[src.len - 8 ..]), src.len - 8);
            const s = ((q0 & mask) +% (q0 >> @splat(32))) +% ((q1 & mask) +% (q1 >> @splat(32)));
            return @reduce(.Add, s);
        }
        if (comptime T == i32) {
            var a0 = widen32Avx2(i32, D4.load(src[0..4]));
            var a1 = widen32Avx2(i32, D4.load(src[4..8]));
            var a2 = widen32Avx2(i32, D4.load(src[8..12]));
            var a3 = widen32Avx2(i32, D4.load(src[12..16]));
            var offset: usize = 16;
            var biased_blocks: usize = 0;

            if (src.len >= 48) {
                const bulk_end = (src.len - 16) & ~@as(usize, 31);
                biased_blocks = bulk_end >> 5;
                const stop = 16 + bulk_end;
                while (offset < stop) : (offset += 32) {
                    const s0 = widen32Avx2(i32, D4.load(src[offset..]));
                    const s1 = widen32Avx2(i32, D4.load(src[offset + 4 ..]));
                    const s2 = widen32Avx2(i32, D4.load(src[offset + 8 ..]));
                    const s3 = widen32Avx2(i32, D4.load(src[offset + 12 ..]));
                    const s4 = widen32Avx2(i32, D4.load(src[offset + 16 ..]));
                    const s5 = widen32Avx2(i32, D4.load(src[offset + 20 ..]));
                    const q = loadBiasedD8(i32, D8.load(src[offset + 24 ..]));
                    a0 +%= s0 +% s4;
                    a1 +%= s1 +% s5;
                    a2 +%= s2 +% (q & mask);
                    a3 +%= s3 +% (q >> @splat(32));
                }
            }
            if ((src.len - offset) >= 16) {
                a0 +%= widen32Avx2(i32, D4.load(src[offset..]));
                a1 +%= widen32Avx2(i32, D4.load(src[offset + 4 ..]));
                a2 +%= widen32Avx2(i32, D4.load(src[offset + 8 ..]));
                a3 +%= widen32Avx2(i32, D4.load(src[offset + 12 ..]));
                offset += 16;
            }
            if ((src.len & 8) != 0) {
                a0 +%= widen32Avx2(i32, D4.load(src[offset..]));
                a1 +%= widen32Avx2(i32, D4.load(src[offset + 4 ..]));
                offset += 8;
            }
            if ((src.len & 4) != 0) {
                a2 +%= widen32Avx2(i32, D4.load(src[offset..]));
            }
            const rem = src.len & 3;
            if (rem != 0) {
                a3 +%= widen32Avx2Masked(i32, D4.load(src[src.len - 4 ..]), rem);
            }
            const combined = (a0 +% a1) +% (a2 +% a3);
            return @reduce(.Add, combined) -% (@as(u64, biased_blocks) << 34);
        } else {
            const init0 = loadBiasedD8(u32, D8.load(src[0..8]));
            const init1 = loadBiasedD8(u32, D8.load(src[8..16]));
            var e0 = init0 & mask;
            var o0 = init0 >> @splat(32);
            var e1 = init1 & mask;
            var o1 = init1 >> @splat(32);
            if (src.len > 16) {
                var offset: usize = 16;
                const bulk_end = src.len & ~@as(usize, 15);
                while (offset < bulk_end) : (offset += 16) {
                    const q0 = loadBiasedD8(u32, D8.load(src[offset..]));
                    const q1 = loadBiasedD8(u32, D8.load(src[offset + 8 ..]));
                    e0 +%= q0 & mask;
                    o0 +%= q0 >> @splat(32);
                    e1 +%= q1 & mask;
                    o1 +%= q1 >> @splat(32);
                }
                if ((src.len & 15) != 0) {
                    if ((src.len & 8) != 0) {
                        const q = loadBiasedD8(u32, D8.load(src[offset..]));
                        e0 +%= q & mask;
                        o0 +%= q >> @splat(32);
                    }
                    const rem = src.len & 7;
                    if (rem != 0) {
                        const q = loadBiasedD8Masked(u32, D8.load(src[src.len - 8 ..]), rem);
                        e1 +%= q & mask;
                        o1 +%= q >> @splat(32);
                    }
                }
            }
            const combined = (e0 +% o0) +% (e1 +% o1);
            return @reduce(.Add, combined);
        }
    } else if (comptime has_sse41) {
        const D2 = blocks.Block(T, .{ .fixed = 2 });
        const D4 = blocks.Block(T, .{ .fixed = 4 });
        var a0 = widen32Sse41(T, D2.load(src[0..2]));
        var a1 = widen32Sse41(T, D2.load(src[2..4]));
        var a2 = widen32Sse41(T, D2.load(src[4..6]));
        var a3 = widen32Sse41(T, D2.load(src[6..8]));
        if (src.len > 8) {
            var offset: usize = 8;
            const bulk_end = src.len & ~@as(usize, 7);
            while (offset < bulk_end) : (offset += 8) {
                a0 +%= widen32Sse41(T, D2.load(src[offset..]));
                a1 +%= widen32Sse41(T, D2.load(src[offset + 2 ..]));
                a2 +%= widen32Sse41(T, D2.load(src[offset + 4 ..]));
                a3 +%= widen32Sse41(T, D2.load(src[offset + 6 ..]));
            }
            if ((src.len & 7) != 0) {
                if ((src.len & 4) != 0) {
                    a0 +%= widen32Sse41(T, D2.load(src[offset..]));
                    a1 +%= widen32Sse41(T, D2.load(src[offset + 2 ..]));
                }
                const rem = src.len & 3;
                if (rem != 0) {
                    const masked: @Vector(4, T) = @bitCast(@as(U8x16, @bitCast(D4.load(src[src.len - 4 ..]))) & ~tail_x86.activeBytes(16, (4 - rem) * 4));
                    const lo2: @Vector(2, T) = @shuffle(T, masked, undefined, [2]i32{ 0, 1 });
                    const hi2: @Vector(2, T) = @shuffle(T, masked, undefined, [2]i32{ 2, 3 });
                    a2 +%= widen32Sse41(T, lo2);
                    a3 +%= widen32Sse41(T, hi2);
                }
            }
        }
        const combined = (a0 +% a1) +% (a2 +% a3);
        return combined[0] +% combined[1];
    } else {
        const D4 = blocks.Block(T, .{ .fixed = 4 });
        const mask: U64x2 = @splat(0x0000_0000_FFFF_FFFF);
        const init0 = loadBiasedD4(T, D4.load(src[0..4]));
        const init1 = loadBiasedD4(T, D4.load(src[4..8]));
        var e0 = init0 & mask;
        var o0 = init0 >> @splat(32);
        var e1 = init1 & mask;
        var o1 = init1 >> @splat(32);
        if (src.len > 8) {
            var offset: usize = 8;
            const bulk_end = src.len & ~@as(usize, 7);
            while (offset < bulk_end) {
                const q0 = loadBiasedD4(T, D4.load(src[offset..]));
                const q1 = loadBiasedD4(T, D4.load(src[offset + 4 ..]));
                e0 +%= q0 & mask;
                o0 +%= q0 >> @splat(32);
                e1 +%= q1 & mask;
                o1 +%= q1 >> @splat(32);
                offset += 8;
                asm volatile (""
                    : [off] "+r" (offset),
                );
            }
            if ((src.len & 7) != 0) {
                if ((src.len & 4) != 0) {
                    const q = loadBiasedD4(T, D4.load(src[offset..]));
                    e0 +%= q & mask;
                    o0 +%= q >> @splat(32);
                }
                const rem = src.len & 3;
                if (rem != 0) {
                    const q = loadBiasedD4Masked(T, D4.load(src[src.len - 4 ..]), rem);
                    e1 +%= q & mask;
                    o1 +%= q >> @splat(32);
                }
            }
        }
        const combined = (e0 +% o0) +% (e1 +% o1);
        return finish32To64(T, combined[0] +% combined[1], src.len);
    }
}
