const std = @import("std");
const builtin = @import("builtin");

const llvm_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const has_neon = builtin.cpu.arch == .aarch64 and builtin.cpu.arch.endian() == .little and
    builtin.zig_backend == .stage2_llvm and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
const has_sse2 = (llvm_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse2)) or has_neon;
const has_ssse3 = (llvm_x86 and has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3)) or has_neon;
const has_sse41 = (llvm_x86 and has_ssse3 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_1)) or has_neon;
const has_sse42 = (llvm_x86 and has_sse41 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2)) or has_neon;
const has_avx2 = llvm_x86 and has_sse42 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

const U32x4 = @Vector(4, u32);
const U32x8 = @Vector(8, u32);
const U64x2 = @Vector(2, u64);
const U64x4 = @Vector(4, u64);
const I64x4 = @Vector(4, i64);

const SIGN64: u64 = @as(u64, 1) << 63;

// Shared 64-byte aligned zero/all-ones mask window for branchless overlapping
// tails: mask32(k) has (32 - k) zero bytes followed by k 0xFF bytes;
// mask16(k) has (16 - k) zero bytes followed by k 0xFF bytes.
pub const TAIL_MASK align(64) = ([_]u8{0x00} ** 32) ++ ([_]u8{0xFF} ** 32);

pub inline fn loadV(comptime V: type, ptr: [*]const @typeInfo(V).vector.child) V {
    return @as(*align(1) const V, @ptrCast(ptr)).*;
}

pub inline fn loadMask32(comptime V: type, byte_count: usize) V {
    return @as(*align(1) const V, @ptrCast(&TAIL_MASK[byte_count])).*;
}

pub inline fn loadMask16(comptime V: type, byte_count: usize) V {
    return @as(*align(1) const V, @ptrCast(&TAIL_MASK[16 + byte_count])).*;
}

// ============================================================================
// u32 -> u32 / u64
// ============================================================================

pub inline fn sumU32(comptime Acc: type, src: []const u32) Acc {
    const len = src.len;
    const ptr = src.ptr;
    if (len < 8) return sumU32Short(Acc, ptr, len);
    if (comptime Acc == u32) {
        if (comptime has_avx2) return sumU32ToU32Avx2(ptr, len);
        if (comptime has_sse41) return sumU32ToU32Sse41(ptr, len);
        return @intCast(@min(sumU32ToU64Sse2(ptr, len), std.math.maxInt(u32)));
    } else {
        if (comptime has_avx2) return sumU32ToU64Avx2(ptr, len);
        return sumU32ToU64Sse2(ptr, len);
    }
}

inline fn sumU32Short(comptime Acc: type, ptr: [*]const u32, len: usize) Acc {
    if (len == 0) return 0;
    if (len == 1) return ptr[0];
    var total: u64 = @as(u64, ptr[0]) + ptr[1];
    if (len >= 4) {
        total += @as(u64, ptr[2]) + ptr[3];
        if (len >= 6) {
            total += @as(u64, ptr[4]) + ptr[5];
            if (len == 7) total += ptr[6];
        } else if (len == 5) {
            total += ptr[4];
        }
    } else if (len == 3) {
        total += ptr[2];
    }
    if (comptime Acc == u32) return @intCast(@min(total, std.math.maxInt(u32)));
    return total;
}

inline fn finishU32x8Rem(r: U32x8) u32 {
    const all1: U32x8 = @splat(0xFFFF_FFFF);
    const acc = r ^ all1;
    const mask32: U64x4 = @splat(0x0000_0000_FFFF_FFFF);
    const q: U64x4 = @bitCast(acc);
    const total: u64 = @reduce(.Add, (q & mask32) +% (q >> @splat(32)));
    return @intCast(@min(total, std.math.maxInt(u32)));
}

// AVX2 u32 -> u32 via complemented headroom accumulator:
//   rem = maxInt(u32) - acc, updated by: rem -= min_u(rem, x)
// Only 2 instructions per 32B (vpminud mem + vpsubd) vs Highway's 3 (vpxor + vpminud + vpaddd)!
inline fn sumU32ToU32Avx2(ptr: [*]const u32, len: usize) u32 {
    if (len >= 256) return @call(.never_inline, sumU32ToU32Avx2Long, .{ ptr, len });
    const all1: U32x8 = @splat(0xFFFF_FFFF);
    var r0: U32x8 = undefined;
    var offset: usize = undefined;

    if (len >= 32) {
        r0 = all1 -% loadV(U32x8, ptr);
        var r1 = all1 -% loadV(U32x8, ptr + 8);
        var r2 = all1 -% loadV(U32x8, ptr + 16);
        var r3 = all1 -% loadV(U32x8, ptr + 24);
        offset = 32;
        while (len - offset >= 32) : (offset += 32) {
            r0 -%= @min(r0, loadV(U32x8, ptr + offset));
            r1 -%= @min(r1, loadV(U32x8, ptr + offset + 8));
            r2 -%= @min(r2, loadV(U32x8, ptr + offset + 16));
            r3 -%= @min(r3, loadV(U32x8, ptr + offset + 24));
        }
        r0 -%= @min(r0, r1 ^ all1);
        r2 -%= @min(r2, r3 ^ all1);
        r0 -%= @min(r0, r2 ^ all1);
    } else {
        r0 = all1 -% loadV(U32x8, ptr);
        offset = 8;
    }

    while (len - offset >= 8) : (offset += 8) {
        r0 -%= @min(r0, loadV(U32x8, ptr + offset));
    }
    const rem = len - offset;
    if (rem != 0) {
        const tail = loadV(U32x8, ptr + len - 8) & loadMask32(U32x8, rem * 4);
        r0 -%= @min(r0, tail);
    }
    return finishU32x8Rem(r0);
}

fn sumU32ToU32Avx2Long(ptr: [*]const u32, len: usize) u32 {
    const all1: U32x8 = @splat(0xFFFF_FFFF);
    const zero: U32x8 = @splat(0);
    var r0: U32x8 = all1;
    var r1: U32x8 = all1;
    var r2: U32x8 = all1;
    var r3: U32x8 = all1;
    var offset: usize = 0;

    // Exponential early-exit probing with 3-instruction lane-zero test (vpcmpeqd + vpmovmskb).
    var probe_groups: usize = 4; // 4 * 32 = 128 u32 (512B)
    while (len - offset >= 32) {
        const groups = @min((len - offset) / 32, probe_groups);
        for (0..groups) |_| {
            r0 -%= @min(r0, loadV(U32x8, ptr + offset));
            r1 -%= @min(r1, loadV(U32x8, ptr + offset + 8));
            r2 -%= @min(r2, loadV(U32x8, ptr + offset + 16));
            r3 -%= @min(r3, loadV(U32x8, ptr + offset + 24));
            offset += 32;
        }
        if (len - offset >= 32) {
            if (@reduce(.Or, r0 == zero)) return std.math.maxInt(u32);
            if (probe_groups <= (1 << 16)) probe_groups *= 2;
        }
    }
    r0 -%= @min(r0, r1 ^ all1);
    r2 -%= @min(r2, r3 ^ all1);
    r0 -%= @min(r0, r2 ^ all1);

    while (len - offset >= 8) : (offset += 8) {
        r0 -%= @min(r0, loadV(U32x8, ptr + offset));
    }
    const rem = len - offset;
    if (rem != 0) {
        const tail = loadV(U32x8, ptr + len - 8) & loadMask32(U32x8, rem * 4);
        r0 -%= @min(r0, tail);
    }
    return finishU32x8Rem(r0);
}

fn sumU32ToU32Sse41(ptr: [*]const u32, len: usize) u32 {
    const all1: U32x4 = @splat(0xFFFF_FFFF);
    var r0: U32x4 = all1;
    var offset: usize = 0;

    if (len >= 16) {
        var r1: U32x4 = all1;
        var r2: U32x4 = all1;
        var r3: U32x4 = all1;
        while (len - offset >= 16) : (offset += 16) {
            r0 -%= @min(r0, loadV(U32x4, ptr + offset));
            r1 -%= @min(r1, loadV(U32x4, ptr + offset + 4));
            r2 -%= @min(r2, loadV(U32x4, ptr + offset + 8));
            r3 -%= @min(r3, loadV(U32x4, ptr + offset + 12));
        }
        r0 -%= @min(r0, r1 ^ all1);
        r2 -%= @min(r2, r3 ^ all1);
        r0 -%= @min(r0, r2 ^ all1);
    }
    while (len - offset >= 4) : (offset += 4) {
        r0 -%= @min(r0, loadV(U32x4, ptr + offset));
    }
    const rem = len - offset;
    if (rem != 0) {
        const tail = loadV(U32x4, ptr + len - 4) & loadMask16(U32x4, rem * 4);
        r0 -%= @min(r0, tail);
    }
    const acc = r0 ^ all1;
    const mask32: U64x2 = @splat(0x0000_0000_FFFF_FFFF);
    const q: U64x2 = @bitCast(acc);
    const total: u64 = @reduce(.Add, (q & mask32) +% (q >> @splat(32)));
    return @intCast(@min(total, std.math.maxInt(u32)));
}

// AVX2 u32 -> u64: 2x2 even/odd split into 4 U64x4 accumulators (e0, o0, e1, o1).
// For len <= 2^31 (8 GiB), sum <= 2^31 * (2^32 - 1) < 2^63, so no outer flush
// loop is needed on the hot path; slices > 8 GiB dispatch to a cold helper.
inline fn sumU32ToU64Avx2(ptr: [*]const u32, len: usize) u64 {
    if (len > (@as(usize, 1) << 31)) {
        @branchHint(.cold);
        return @call(.never_inline, sumU32ToU64Avx2Huge, .{ ptr, len });
    }
    const mask32: U64x4 = @splat(0x0000_0000_FFFF_FFFF);
    if (len < 16) {
        const q0: U64x4 = @bitCast(loadV(U32x8, ptr));
        var s = (q0 & mask32) +% (q0 >> @splat(32));
        if (len > 8) {
            const q1: U64x4 = @bitCast(loadV(U32x8, ptr + len - 8) & loadMask32(U32x8, (len - 8) * 4));
            s +%= (q1 & mask32) +% (q1 >> @splat(32));
        }
        return @reduce(.Add, s);
    }
    const init0: U64x4 = @bitCast(loadV(U32x8, ptr));
    const init1: U64x4 = @bitCast(loadV(U32x8, ptr + 8));
    var e0 = init0 & mask32;
    var o0 = init0 >> @splat(32);
    var e1 = init1 & mask32;
    var o1 = init1 >> @splat(32);
    var offset: usize = 16;

    while (len - offset >= 16) : (offset += 16) {
        const q0: U64x4 = @bitCast(loadV(U32x8, ptr + offset));
        const q1: U64x4 = @bitCast(loadV(U32x8, ptr + offset + 8));
        e0 +%= q0 & mask32;
        o0 +%= q0 >> @splat(32);
        e1 +%= q1 & mask32;
        o1 +%= q1 >> @splat(32);
    }
    var combined = (e0 +% o0) +% (e1 +% o1);
    if (len - offset >= 8) {
        const q: U64x4 = @bitCast(loadV(U32x8, ptr + offset));
        combined +%= (q & mask32) +% (q >> @splat(32));
        offset += 8;
    }
    const rem = len - offset;
    if (rem != 0) {
        const q: U64x4 = @bitCast(loadV(U32x8, ptr + len - 8) & loadMask32(U32x8, rem * 4));
        combined +%= (q & mask32) +% (q >> @splat(32));
    }
    return @reduce(.Add, combined);
}

fn sumU32ToU64Avx2Huge(ptr: [*]const u32, len: usize) u64 {
    const chunk: usize = @as(usize, 1) << 30;
    var total: u64 = 0;
    var offset: usize = 0;
    while (offset < len) {
        const n = @min(len - offset, chunk);
        const part = if (n < 8) sumU32Short(u64, ptr + offset, n) else sumU32ToU64Avx2(ptr + offset, n);
        total +|= part;
        if (total == std.math.maxInt(u64)) return std.math.maxInt(u64);
        offset += n;
    }
    return total;
}

fn sumU32ToU64Sse2(ptr: [*]const u32, len: usize) u64 {
    const mask32: U64x2 = @splat(0x0000_0000_FFFF_FFFF);
    var total: u64 = 0;
    var offset: usize = 0;
    while (len - offset >= 16) {
        var e0: U64x2 = @splat(0);
        var o0: U64x2 = @splat(0);
        var e1: U64x2 = @splat(0);
        var o1: U64x2 = @splat(0);
        const groups = @min((len - offset) / 16, @as(usize, 1) << 26);
        for (0..groups) |_| {
            const q0: U64x2 = @bitCast(loadV(U32x4, ptr + offset));
            const q1: U64x2 = @bitCast(loadV(U32x4, ptr + offset + 4));
            const q2: U64x2 = @bitCast(loadV(U32x4, ptr + offset + 8));
            const q3: U64x2 = @bitCast(loadV(U32x4, ptr + offset + 12));
            e0 +%= (q0 & mask32) +% (q2 & mask32);
            o0 +%= (q0 >> @splat(32)) +% (q2 >> @splat(32));
            e1 +%= (q1 & mask32) +% (q3 & mask32);
            o1 +%= (q1 >> @splat(32)) +% (q3 >> @splat(32));
            offset += 16;
        }
        total +|= @reduce(.Add, (e0 +% o0) +% (e1 +% o1));
        if (total == std.math.maxInt(u64)) return std.math.maxInt(u64);
    }
    if (len - offset >= 4) {
        var e: U64x2 = @splat(0);
        var o: U64x2 = @splat(0);
        while (len - offset >= 4) : (offset += 4) {
            const q: U64x2 = @bitCast(loadV(U32x4, ptr + offset));
            e +%= q & mask32;
            o +%= q >> @splat(32);
        }
        total +|= @reduce(.Add, e +% o);
    }
    const rem = len - offset;
    if (rem != 0) {
        const q: U64x2 = @bitCast(loadV(U32x4, ptr + len - 4) & loadMask16(U32x4, rem * 4));
        total +|= @reduce(.Add, (q & mask32) +% (q >> @splat(32)));
    }
    return total;
}

// ============================================================================
// u64 -> u64
// ============================================================================

pub inline fn sumU64(src: []const u64) u64 {
    const len = src.len;
    const ptr = src.ptr;
    if (len < 16) return sumU64Short(ptr, len);
    if (comptime has_avx2) return sumU64Avx2(ptr, len);
    return sumU64Scalar4Way(ptr, len);
}

inline fn sumU64Short(ptr: [*]const u64, len: usize) u64 {
    if (len == 0) return 0;
    if (len == 1) return ptr[0];
    if (len == 2) return ptr[0] +| ptr[1];
    if (len == 3) return (ptr[0] +| ptr[1]) +| ptr[2];
    var s0: u128 = @as(u128, ptr[0]) + ptr[1];
    var s1: u128 = @as(u128, ptr[2]) + ptr[3];
    var i: usize = 4;
    while (i + 2 <= len) : (i += 2) {
        s0 += ptr[i];
        s1 += ptr[i + 1];
    }
    if (i < len) s0 += ptr[i];
    const total = s0 + s1;
    if (total > std.math.maxInt(u64)) return std.math.maxInt(u64);
    return @truncate(total);
}

inline fn biasedAdd64x4(old: I64x4, v: U64x4, ov: *I64x4) I64x4 {
    const next: I64x4 = @bitCast(@as(U64x4, @bitCast(old)) +% v);
    const carry: I64x4 = @select(i64, old > next, @as(I64x4, @splat(-1)), @as(I64x4, @splat(0)));
    ov.* |= carry;
    return next;
}

// AVX2 u64 -> u64 via sign-biased 64-bit addition + signed compare carry detection.
inline fn sumU64Avx2(ptr: [*]const u64, len: usize) u64 {
    if (len >= 128) return @call(.never_inline, sumU64Avx2Long, .{ ptr, len });
    const sign: U64x4 = @splat(SIGN64);
    var a0: I64x4 = @bitCast(loadV(U64x4, ptr) ^ sign);
    var a1: I64x4 = @bitCast(loadV(U64x4, ptr + 4) ^ sign);
    var a2: I64x4 = @bitCast(loadV(U64x4, ptr + 8) ^ sign);
    var a3: I64x4 = @bitCast(loadV(U64x4, ptr + 12) ^ sign);
    var ov0: I64x4 = @splat(0);
    var ov1: I64x4 = @splat(0);
    var offset: usize = 16;

    while (len - offset >= 16) : (offset += 16) {
        a0 = biasedAdd64x4(a0, loadV(U64x4, ptr + offset), &ov0);
        a1 = biasedAdd64x4(a1, loadV(U64x4, ptr + offset + 4), &ov1);
        a2 = biasedAdd64x4(a2, loadV(U64x4, ptr + offset + 8), &ov0);
        a3 = biasedAdd64x4(a3, loadV(U64x4, ptr + offset + 12), &ov1);
    }
    while (len - offset >= 4) : (offset += 4) {
        a0 = biasedAdd64x4(a0, loadV(U64x4, ptr + offset), &ov0);
    }
    const rem = len - offset;
    if (rem != 0) {
        const tail = loadV(U64x4, ptr + len - 4) & loadMask32(U64x4, rem * 8);
        a0 = biasedAdd64x4(a0, tail, &ov0);
    }
    return finishBiased64x4(a0, a1, a2, a3, ov0, ov1);
}

fn sumU64Avx2Long(ptr: [*]const u64, len: usize) u64 {
    const sign: U64x4 = @splat(SIGN64);
    var a0: I64x4 = @bitCast(sign);
    var a1: I64x4 = a0;
    var a2: I64x4 = a0;
    var a3: I64x4 = a0;
    var ov0: I64x4 = @splat(0);
    var ov1: I64x4 = @splat(0);
    var offset: usize = 0;

    // Exponential early-exit probing starting at 64 u64s (2 unrolled 32-u64 steps = 512B).
    var probe_pairs: usize = 2;
    while (len - offset >= 32) {
        const pairs = @min((len - offset) / 32, probe_pairs);
        for (0..pairs) |_| {
            const t0 = biasedAdd64x4(a0, loadV(U64x4, ptr + offset), &ov0);
            const t1 = biasedAdd64x4(a1, loadV(U64x4, ptr + offset + 4), &ov1);
            const t2 = biasedAdd64x4(a2, loadV(U64x4, ptr + offset + 8), &ov0);
            const t3 = biasedAdd64x4(a3, loadV(U64x4, ptr + offset + 12), &ov1);
            a0 = biasedAdd64x4(t0, loadV(U64x4, ptr + offset + 16), &ov0);
            a1 = biasedAdd64x4(t1, loadV(U64x4, ptr + offset + 20), &ov1);
            a2 = biasedAdd64x4(t2, loadV(U64x4, ptr + offset + 24), &ov0);
            a3 = biasedAdd64x4(t3, loadV(U64x4, ptr + offset + 28), &ov1);
            offset += 32;
        }
        if (len - offset >= 32) {
            if (@reduce(.Or, ov0 | ov1) != 0) return std.math.maxInt(u64);
            if (probe_pairs <= (1 << 16)) probe_pairs *= 2;
        }
    }
    if (len - offset >= 16) {
        a0 = biasedAdd64x4(a0, loadV(U64x4, ptr + offset), &ov0);
        a1 = biasedAdd64x4(a1, loadV(U64x4, ptr + offset + 4), &ov1);
        a2 = biasedAdd64x4(a2, loadV(U64x4, ptr + offset + 8), &ov0);
        a3 = biasedAdd64x4(a3, loadV(U64x4, ptr + offset + 12), &ov1);
        offset += 16;
    }
    while (len - offset >= 4) : (offset += 4) {
        a0 = biasedAdd64x4(a0, loadV(U64x4, ptr + offset), &ov0);
    }
    const rem = len - offset;
    if (rem != 0) {
        const tail = loadV(U64x4, ptr + len - 4) & loadMask32(U64x4, rem * 8);
        a0 = biasedAdd64x4(a0, tail, &ov0);
    }
    return finishBiased64x4(a0, a1, a2, a3, ov0, ov1);
}

inline fn finishBiased64x4(a0_in: I64x4, a1: I64x4, a2_in: I64x4, a3: I64x4, ov0_in: I64x4, ov1_in: I64x4) u64 {
    const sign: U64x4 = @splat(SIGN64);
    var a0 = a0_in;
    var a2 = a2_in;
    var ov0 = ov0_in;
    var ov1 = ov1_in;
    a0 = biasedAdd64x4(a0, @as(U64x4, @bitCast(a1)) ^ sign, &ov0);
    a2 = biasedAdd64x4(a2, @as(U64x4, @bitCast(a3)) ^ sign, &ov1);
    a0 = biasedAdd64x4(a0, @as(U64x4, @bitCast(a2)) ^ sign, &ov0);
    if (@reduce(.Or, ov0 | ov1) != 0) return std.math.maxInt(u64);
    const lanes: [4]u64 = @bitCast(@as(U64x4, @bitCast(a0)) ^ sign);
    return (lanes[0] +| lanes[1]) +| (lanes[2] +| lanes[3]);
}

// Baseline SSE2 & x86_64_v2 u64 -> u64: 4-way unrolled u128 (addq + adcq).
fn sumU64Scalar4Way(ptr: [*]const u64, len: usize) u64 {
    var s0: u128 = 0;
    var s1: u128 = 0;
    var s2: u128 = 0;
    var s3: u128 = 0;
    var offset: usize = 0;
    var probe_groups: usize = 16; // 64 u64s = 512B
    while (len - offset >= 4) {
        const groups = @min((len - offset) / 4, probe_groups);
        for (0..groups) |_| {
            s0 += ptr[offset];
            s1 += ptr[offset + 1];
            s2 += ptr[offset + 2];
            s3 += ptr[offset + 3];
            offset += 4;
        }
        if (len - offset >= 4) {
            if (((s0 | s1 | s2 | s3) >> 64) != 0) return std.math.maxInt(u64);
            if (probe_groups <= (1 << 16)) probe_groups *= 2;
        }
    }
    var total = (s0 + s1) + (s2 + s3);
    while (offset < len) : (offset += 1) total += ptr[offset];
    if (total > std.math.maxInt(u64)) return std.math.maxInt(u64);
    return @truncate(total);
}
