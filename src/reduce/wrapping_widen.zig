const std = @import("std");
const builtin = @import("builtin");
const blocks = @import("../block.zig");

const llvm_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const has_sse2 = llvm_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
const has_avx2 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

const I16x8 = @Vector(8, i16);
const U16x8 = @Vector(8, u16);
const I16x16 = @Vector(16, i16);
const U16x16 = @Vector(16, u16);
const I32x4 = @Vector(4, i32);
const U32x4 = @Vector(4, u32);
const I32x8 = @Vector(8, i32);
const U32x8 = @Vector(8, u32);
const I64x2 = @Vector(2, i64);
const U64x2 = @Vector(2, u64);
const I64x4 = @Vector(4, i64);
const U64x4 = @Vector(4, u64);

/// Returns true iff every possible value of T fits Acc without conversion trap,
/// T is strictly narrower than Acc, and Acc is a standard 16/32/64-bit integer.
pub fn supported(comptime T: type, comptime Acc: type) bool {
    const ti = @typeInfo(T);
    const ai = @typeInfo(Acc);
    if (ti != .int or ai != .int) return false;
    const tb = ti.int.bits;
    const ab = ai.int.bits;
    if (tb >= ab) return false;
    if (ab != 16 and ab != 32 and ab != 64) return false;
    // Signed inputs cannot safely widen into unsigned accumulators (negatives trap).
    if (ti.int.signedness == .signed and ai.int.signedness == .unsigned) return false;
    return tb == 8 or tb == 16 or tb == 32;
}

inline fn pmaddWd128(a: I16x8, b: I16x8) I32x4 {
    return @extern(*const fn (I16x8, I16x8) callconv(.c) I32x4, .{
        .name = "llvm.x86.sse2.pmadd.wd",
    })(a, b);
}

inline fn pmaddWd256(a: I16x16, b: I16x16) I32x8 {
    return @extern(*const fn (I16x16, I16x16) callconv(.c) I32x8, .{
        .name = "llvm.x86.avx2.pmadd.wd",
    })(a, b);
}

inline fn finishModular(comptime Acc: type, total_u64: u64) Acc {
    const U = @Int(.unsigned, @bitSizeOf(Acc));
    return @bitCast(@as(U, @truncate(total_u64)));
}

// Modular widening sum: every T value is representable in Acc, so modular
// addition may be reassociated without losing a conversion trap.
pub fn sum(comptime T: type, comptime Acc: type, src: []const T) Acc {
    comptime {
        if (!supported(T, Acc)) @compileError("unsupported wrapping widening pair");
    }
    if (comptime @bitSizeOf(T) == 16) {
        if (comptime has_avx2) return sum16Avx2(T, Acc, src);
        if (comptime has_sse2) return sum16Sse2(T, Acc, src);
        return sum16Portable(T, Acc, src);
    }
    if (comptime @bitSizeOf(T) == 32) {
        if (comptime T == u32) return sumU32To64(Acc, src);
        if (comptime has_avx2) return sumI32ToI64Avx2(src);
        if (comptime has_sse2) return sumI32ToI64Sse2(src);
        return sumWideningGeneric(T, Acc, src);
    }
    // Portable fallback for 8-bit inputs (non-x86 or non-LLVM backend).
    return sum8Portable(T, Acc, src);
}

// ---------------------------------------------------------------------------
// 16-bit -> 32/64-bit on x86-64 AVX2 via VPMADDWD (32 bytes/instruction)
// For u16: x ^ 0x8000 = x - 32768 (exact i16); add back vectorized_count << 15.
// For 64-bit Acc: accumulate up to 512 4-way iterations (64 KB) per flush in
// i32x8 so the sum of all 8 lanes stays strictly within [-1.08e9, +1.08e9].
// ---------------------------------------------------------------------------

fn sum16Avx2(comptime T: type, comptime Acc: type, src: []const T) Acc {
    const D16 = blocks.Block(T, .{ .fixed = 16 });
    const D8 = blocks.Block(T, .{ .fixed = 8 });
    const ones16: I16x16 = @splat(1);
    const ones8: I16x8 = @splat(1);
    const bias16: U16x16 = @splat(0x8000);
    const bias8: U16x8 = @splat(0x8000);
    var offset: usize = 0;

    if (comptime @bitSizeOf(Acc) == 32) {
        var acc: [4]I32x8 = @splat(@splat(0));
        while (src.len - offset >= 64) : (offset += 64) {
            inline for (0..4) |i| {
                const raw = D16.load(src[offset + i * 16 ..]);
                acc[i] +%= if (T == u16)
                    pmaddWd256(@bitCast(raw ^ bias16), ones16)
                else
                    pmaddWd256(ones16, raw);
            }
        }
        var combined = (acc[0] +% acc[1]) +% (acc[2] +% acc[3]);
        while (src.len - offset >= 16) : (offset += 16) {
            const raw = D16.load(src[offset..]);
            combined +%= if (T == u16)
                pmaddWd256(@bitCast(raw ^ bias16), ones16)
            else
                pmaddWd256(ones16, raw);
        }
        var total_i32: i32 = @reduce(.Add, combined);
        if (src.len - offset >= 8) {
            const raw = D8.load(src[offset..]);
            const p = if (T == u16)
                pmaddWd128(@bitCast(raw ^ bias8), ones8)
            else
                pmaddWd128(ones8, raw);
            total_i32 +%= @reduce(.Add, p);
            offset += 8;
        }
        if (comptime T == u16) {
            var total_u32: u32 = @as(u32, @bitCast(total_i32)) +% (@as(u32, @truncate(offset)) *% 32768);
            for (src[offset..]) |value| total_u32 +%= value;
            return @bitCast(total_u32);
        }
        for (src[offset..]) |value| total_i32 +%= value;
        return @bitCast(total_i32);
    } else {
        var total_i64: i64 = 0;
        while (src.len - offset >= 64) {
            var acc: [4]I32x8 = @splat(@splat(0));
            const groups = @min((src.len - offset) / 64, 512);
            for (0..groups) |_| {
                inline for (0..4) |i| {
                    const raw = D16.load(src[offset + i * 16 ..]);
                    acc[i] +%= if (T == u16)
                        pmaddWd256(@bitCast(raw ^ bias16), ones16)
                    else
                        pmaddWd256(ones16, raw);
                }
                offset += 64;
            }
            const combined = (acc[0] +% acc[1]) +% (acc[2] +% acc[3]);
            total_i64 +%= @as(i64, @reduce(.Add, combined));
        }
        if (src.len - offset >= 16) {
            var tail32: I32x8 = @splat(0);
            while (src.len - offset >= 16) : (offset += 16) {
                const raw = D16.load(src[offset..]);
                tail32 +%= if (T == u16)
                    pmaddWd256(@bitCast(raw ^ bias16), ones16)
                else
                    pmaddWd256(ones16, raw);
            }
            total_i64 +%= @as(i64, @reduce(.Add, tail32));
        }
        if (src.len - offset >= 8) {
            const raw = D8.load(src[offset..]);
            const p = if (T == u16)
                pmaddWd128(@bitCast(raw ^ bias8), ones8)
            else
                pmaddWd128(ones8, raw);
            total_i64 +%= @as(i64, @reduce(.Add, p));
            offset += 8;
        }
        if (comptime T == u16) {
            var total_u64: u64 = @as(u64, @bitCast(total_i64)) +% (@as(u64, offset) << 15);
            for (src[offset..]) |value| total_u64 +%= value;
            return @bitCast(total_u64);
        }
        for (src[offset..]) |value| total_i64 +%= value;
        return @bitCast(total_i64);
    }
}

// ---------------------------------------------------------------------------
// 16-bit -> 32/64-bit on x86-64 SSE2 (baseline & x86_64_v2) via PMADDWD
// ---------------------------------------------------------------------------

fn sum16Sse2(comptime T: type, comptime Acc: type, src: []const T) Acc {
    const D8 = blocks.Block(T, .{ .fixed = 8 });
    const ones8: I16x8 = @splat(1);
    const bias8: U16x8 = @splat(0x8000);
    var offset: usize = 0;

    if (comptime @bitSizeOf(Acc) == 32) {
        var acc: [4]I32x4 = @splat(@splat(0));
        while (src.len - offset >= 32) : (offset += 32) {
            inline for (0..4) |i| {
                const raw = D8.load(src[offset + i * 8 ..]);
                acc[i] +%= if (T == u16)
                    pmaddWd128(@bitCast(raw ^ bias8), ones8)
                else
                    pmaddWd128(ones8, raw);
            }
        }
        var combined = (acc[0] +% acc[1]) +% (acc[2] +% acc[3]);
        while (src.len - offset >= 8) : (offset += 8) {
            const raw = D8.load(src[offset..]);
            combined +%= if (T == u16)
                pmaddWd128(@bitCast(raw ^ bias8), ones8)
            else
                pmaddWd128(ones8, raw);
        }
        var total_i32: i32 = @reduce(.Add, combined);
        if (comptime T == u16) {
            var total_u32: u32 = @as(u32, @bitCast(total_i32)) +% (@as(u32, @truncate(offset)) *% 32768);
            for (src[offset..]) |value| total_u32 +%= value;
            return @bitCast(total_u32);
        }
        for (src[offset..]) |value| total_i32 +%= value;
        return @bitCast(total_i32);
    } else {
        var total_i64: i64 = 0;
        // 1024 * 4 * 4 lanes * 65536 = 1,073,741,824 < 2^31.
        while (src.len - offset >= 32) {
            var acc: [4]I32x4 = @splat(@splat(0));
            const groups = @min((src.len - offset) / 32, 1024);
            for (0..groups) |_| {
                inline for (0..4) |i| {
                    const raw = D8.load(src[offset + i * 8 ..]);
                    acc[i] +%= if (T == u16)
                        pmaddWd128(@bitCast(raw ^ bias8), ones8)
                    else
                        pmaddWd128(ones8, raw);
                }
                offset += 32;
            }
            const combined = (acc[0] +% acc[1]) +% (acc[2] +% acc[3]);
            total_i64 +%= @as(i64, @reduce(.Add, combined));
        }
        if (src.len - offset >= 8) {
            var tail32: I32x4 = @splat(0);
            while (src.len - offset >= 8) : (offset += 8) {
                const raw = D8.load(src[offset..]);
                tail32 +%= if (T == u16)
                    pmaddWd128(@bitCast(raw ^ bias8), ones8)
                else
                    pmaddWd128(ones8, raw);
            }
            total_i64 +%= @as(i64, @reduce(.Add, tail32));
        }
        if (comptime T == u16) {
            var total_u64: u64 = @as(u64, @bitCast(total_i64)) +% (@as(u64, offset) << 15);
            for (src[offset..]) |value| total_u64 +%= value;
            return @bitCast(total_u64);
        }
        for (src[offset..]) |value| total_i64 +%= value;
        return @bitCast(total_i64);
    }
}

// ---------------------------------------------------------------------------
// 32-bit -> 64-bit sums:
// - u32 -> u64/i64: full-width 64-bit bitCast + separate even/odd mask+shift
//   (avoids Port-5 VPMOVZXDQ bottleneck, winning on both P-cores and E-cores,
//   and works natively on AVX2, SSE2, NEON, RVV, and Wasm).
// - i32 -> i64 on AVX2: 4:1 hybrid of VPMOVSXDQ (Port 5) and biased bitmask
//   (Ports 0/1) to saturate all vector execution ports.
// - i32 -> i64 on SSE2 baseline: biased bitmask (pure SSE2; PMOVSXDQ is SSE4.1).
// ---------------------------------------------------------------------------

fn sumU32To64(comptime Acc: type, src: []const u32) Acc {
    const D64 = blocks.Block(u64, .native);
    const lanes = D64.N; // 4 on AVX2 (8 u32/load), 2 on SSE2/NEON (4 u32/load)
    if (comptime lanes < 2) return sumWideningGeneric(u32, Acc, src);

    const In = blocks.Block(u32, .{ .fixed = 2 * lanes });
    const mask: D64.V = @splat(0x0000_0000_FFFF_FFFF);
    var e0: D64.V = @splat(0);
    var o0: D64.V = @splat(0);
    var e1: D64.V = @splat(0);
    var o1: D64.V = @splat(0);
    var offset: usize = 0;

    while (src.len - offset >= 4 * lanes) : (offset += 4 * lanes) {
        const q0: D64.V = @bitCast(In.load(src[offset..]));
        const q1: D64.V = @bitCast(In.load(src[offset + 2 * lanes ..]));
        e0 +%= q0 & mask;
        o0 +%= q0 >> @splat(32);
        e1 +%= q1 & mask;
        o1 +%= q1 >> @splat(32);
    }
    var combined = (e0 +% o0) +% (e1 +% o1);
    while (src.len - offset >= 2 * lanes) : (offset += 2 * lanes) {
        const q: D64.V = @bitCast(In.load(src[offset..]));
        combined +%= (q & mask) +% (q >> @splat(32));
    }
    var result: u64 = @reduce(.Add, combined);
    for (src[offset..]) |value| result +%= value;
    return @bitCast(result);
}

fn sumI32ToI64Avx2(src: []const i32) i64 {
    const D4 = blocks.Block(i32, .{ .fixed = 4 });
    const D8 = blocks.Block(i32, .{ .fixed = 8 });
    var offset: usize = 0;

    if (src.len < 96) {
        var acc: [4]I64x4 = @splat(@splat(0));
        while (src.len - offset >= 16) : (offset += 16) {
            inline for (0..4) |i| acc[i] +%= @as(I64x4, @intCast(D4.load(src[offset + i * 4 ..])));
        }
        var combined = (acc[0] +% acc[1]) +% (acc[2] +% acc[3]);
        while (src.len - offset >= 4) : (offset += 4) {
            combined +%= @as(I64x4, @intCast(D4.load(src[offset..])));
        }
        var result: i64 = @reduce(.Add, combined);
        for (src[offset..]) |value| result +%= value;
        return result;
    }

    const sign_mask: U64x4 = @splat(0x8000_0000_8000_0000);
    const low_mask: U64x4 = @splat(0x0000_0000_FFFF_FFFF);
    var s0: I64x4 = @splat(0);
    var s1: I64x4 = @splat(0);
    var e0: U64x4 = @splat(0);
    var o0: U64x4 = @splat(0);
    var biased: usize = 0;

    // 4x VPMOVSXDQ (Port 5, 16 elems) + 1x biased mask/shift (P0/P1, 8 elems).
    while (src.len - offset >= 24) : (offset += 24) {
        s0 +%= @as(I64x4, @intCast(D4.load(src[offset..])));
        s1 +%= @as(I64x4, @intCast(D4.load(src[offset + 4 ..])));
        s0 +%= @as(I64x4, @intCast(D4.load(src[offset + 8 ..])));
        s1 +%= @as(I64x4, @intCast(D4.load(src[offset + 12 ..])));
        const q: U64x4 = @as(U64x4, @bitCast(D8.load(src[offset + 16 ..]))) ^ sign_mask;
        e0 +%= q & low_mask;
        o0 +%= q >> @splat(32);
        biased += 8;
    }
    var combined = s0 +% s1;
    while (src.len - offset >= 4) : (offset += 4) {
        combined +%= @as(I64x4, @intCast(D4.load(src[offset..])));
    }
    const u_part: u64 = @reduce(.Add, e0 +% o0) -% (@as(u64, biased) << 31);
    var result: i64 = @reduce(.Add, combined) +% @as(i64, @bitCast(u_part));
    for (src[offset..]) |value| result +%= value;
    return result;
}

fn sumI32ToI64Sse2(src: []const i32) i64 {
    const D4 = blocks.Block(i32, .{ .fixed = 4 });
    const sign_mask: U64x2 = @splat(0x8000_0000_8000_0000);
    const low_mask: U64x2 = @splat(0x0000_0000_FFFF_FFFF);
    var e0: U64x2 = @splat(0);
    var o0: U64x2 = @splat(0);
    var e1: U64x2 = @splat(0);
    var o1: U64x2 = @splat(0);
    var offset: usize = 0;

    while (src.len - offset >= 8) : (offset += 8) {
        const q0: U64x2 = @as(U64x2, @bitCast(D4.load(src[offset..]))) ^ sign_mask;
        const q1: U64x2 = @as(U64x2, @bitCast(D4.load(src[offset + 4 ..]))) ^ sign_mask;
        e0 +%= q0 & low_mask;
        o0 +%= q0 >> @splat(32);
        e1 +%= q1 & low_mask;
        o1 +%= q1 >> @splat(32);
    }
    var combined = (e0 +% o0) +% (e1 +% o1);
    while (src.len - offset >= 4) : (offset += 4) {
        const q: U64x2 = @as(U64x2, @bitCast(D4.load(src[offset..]))) ^ sign_mask;
        combined +%= (q & low_mask) +% (q >> @splat(32));
    }
    const u_total: u64 = @reduce(.Add, combined) -% (@as(u64, offset) << 31);
    var result: i64 = @bitCast(u_total);
    for (src[offset..]) |value| result +%= value;
    return result;
}

// ---------------------------------------------------------------------------
// Portable widening fallbacks (aarch64 NEON, riscv64, wasm32, non-LLVM)
// ---------------------------------------------------------------------------

fn sum16Portable(comptime T: type, comptime Acc: type, src: []const T) Acc {
    const Mid = if (T == u16) u32 else i32;
    const D32 = blocks.Block(Mid, .native);
    if (comptime D32.N <= 1 or @bitSizeOf(Acc) == 32) return sumWideningGeneric(T, Acc, src);

    const In = blocks.Block(T, .{ .fixed = D32.N });
    const ways = 4;
    // Bound 4 * groups * D32.N * 65536 < 2^31 (signed) or 2^32 (unsigned).
    const max_groups: usize = 4096 / D32.N;
    var total: if (T == u16) u64 else i64 = 0;
    var offset: usize = 0;

    while (src.len - offset >= ways * D32.N) {
        var acc: [ways]D32.V = @splat(@splat(0));
        const groups = @min((src.len - offset) / (ways * D32.N), max_groups);
        for (0..groups) |_| {
            inline for (0..ways) |i| acc[i] +%= @as(D32.V, @intCast(In.load(src[offset + i * D32.N ..])));
            offset += ways * D32.N;
        }
        const combined = (acc[0] +% acc[1]) +% (acc[2] +% acc[3]);
        total +%= @reduce(.Add, combined);
    }
    if (src.len - offset >= D32.N) {
        var tail: D32.V = @splat(0);
        while (src.len - offset >= D32.N) : (offset += D32.N)
            tail +%= @as(D32.V, @intCast(In.load(src[offset..])));
        total +%= @reduce(.Add, tail);
    }
    for (src[offset..]) |value| total +%= value;
    return @bitCast(total);
}

fn sum8Portable(comptime T: type, comptime Acc: type, src: []const T) Acc {
    const Mid = if (T == u8) u16 else i16;
    const D16 = blocks.Block(Mid, .native);
    if (comptime D16.N <= 1 or @bitSizeOf(Acc) == 16) return sumWideningGeneric(T, Acc, src);

    const In = blocks.Block(T, .{ .fixed = D16.N });
    const ways = 4;
    // Each lane accumulates <= 32 iterations * 255 = 8160 (u16) or 32*128 = 4096 (i16).
    // Even after combining 4 ways, lane max <= 32640 (u16) or 16384 (i16) - no overflow.
    const max_groups: usize = 32;
    const Wide = if (T == u8) u64 else i64;
    var total: Wide = 0;
    var offset: usize = 0;

    while (src.len - offset >= ways * D16.N) {
        var acc: [ways]D16.V = @splat(@splat(0));
        const groups = @min((src.len - offset) / (ways * D16.N), max_groups);
        for (0..groups) |_| {
            inline for (0..ways) |i| acc[i] +%= @as(D16.V, @intCast(In.load(src[offset + i * D16.N ..])));
            offset += ways * D16.N;
        }
        const combined = (acc[0] +% acc[1]) +% (acc[2] +% acc[3]);
        const W32 = @Vector(D16.N, if (T == u8) u32 else i32);
        total +%= @reduce(.Add, @as(W32, @intCast(combined)));
    }
    if (src.len - offset >= D16.N) {
        var tail: D16.V = @splat(0);
        while (src.len - offset >= D16.N) : (offset += D16.N)
            tail +%= @as(D16.V, @intCast(In.load(src[offset..])));
        const W32 = @Vector(D16.N, if (T == u8) u32 else i32);
        total +%= @reduce(.Add, @as(W32, @intCast(tail)));
    }
    for (src[offset..]) |value| total +%= value;
    return finishModular(Acc, @bitCast(total));
}

fn sumWideningGeneric(comptime T: type, comptime Acc: type, src: []const T) Acc {
    const D = blocks.Block(Acc, .native);
    const Input = blocks.Block(T, .{ .fixed = D.N });
    const ways = 4;
    var accumulators: [ways]D.V = @splat(@splat(0));
    var offset: usize = 0;
    while (src.len - offset >= ways * D.N) : (offset += ways * D.N) {
        inline for (0..ways) |i| accumulators[i] +%= @as(D.V, @intCast(Input.load(src[offset + i * D.N ..])));
    }
    var combined = (accumulators[0] +% accumulators[1]) +% (accumulators[2] +% accumulators[3]);
    while (src.len - offset >= D.N) : (offset += D.N)
        combined +%= @as(D.V, @intCast(Input.load(src[offset..])));
    var result: Acc = @reduce(.Add, combined);
    for (src[offset..]) |value| result +%= @intCast(value);
    return result;
}
