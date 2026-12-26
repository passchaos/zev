//! Branchless & parallel-BSF baseline x86-64 GPR compaction and backward
//! expansion kernels for 8-byte elements (`u64`, `i64`, `f64`).
//! Uses strictly base x86-64 instructions (`shl/shr`, `adc/sbb`, `cmov`, `bsf`).
const base = @import("compact_baseline_x86.zig");

// Shifts LSB of bits into CF and adds CF to out (2 uops, pure x86-64 baseline).
pub inline fn stepCompress32(bits: *u32, out: *usize) void {
    var b = bits.*;
    var o = out.*;
    asm (
        \\shrl $1, %[b]
        \\adcq $0, %[o]
        : [b] "+r" (b),
          [o] "+r" (o),
        :
        : .{ .cc = true }
    );
    bits.* = b;
    out.* = o;
}

// Shifts MSB of bits into CF: if CF==1 keeps val & decrements idx; else selects fill.
pub inline fn stepExpand64(bits: *u32, inp: *usize, val: u64, fill: u64) u64 {
    var b = bits.*;
    var idx = inp.*;
    var out = val;
    asm (
        \\shll $1, %[b]
        \\cmovncq %[fill], %[out]
        \\sbbq $0, %[idx]
        : [b] "+r" (b),
          [out] "+r" (out),
          [idx] "+r" (idx),
        : [fill] "r" (fill),
        : .{ .cc = true }
    );
    bits.* = b;
    inp.* = idx;
    return out;
}

pub inline fn compress8Branchless(comptime T: type, src: [*]const T, dst: [*]T, output: *usize, mask: u8) void {
    var m: u32 = mask;
    var out = output.*;
    inline for (0..8) |k| {
        dst[out] = src[k];
        stepCompress32(&m, &out);
    }
    output.* = out;
}

pub inline fn compress32Branchless(comptime T: type, src: [*]const T, dst: [*]T, output: *usize, mask: u32) void {
    var m = mask;
    var out = output.*;
    var i: usize = 0;
    while (i < 32) : (i += 8) {
        inline for (0..8) |k| {
            dst[out] = src[i + k];
            stepCompress32(&m, &out);
        }
    }
    output.* = out;
}

// 2-chain parallel BSF 64-element compaction (zero overhang, half load/store traffic at ~50%).
pub inline fn compress64BsfParallel(comptime T: type, src: [*]const T, dst: [*]T, output: *usize, bits64: u64, cnt: usize) void {
    var lo: u32 = @truncate(bits64);
    var hi: u32 = @truncate(bits64 >> 32);
    const c_lo: usize = @popCount(lo);
    var out1 = output.*;
    var out2 = out1 + c_lo;
    const src_hi = src + 32;
    while (lo != 0 and hi != 0) {
        const l1 = base.ctzNonZero32(lo);
        const l2 = base.ctzNonZero32(hi);
        lo &= lo - 1;
        hi &= hi - 1;
        dst[out1] = src[l1];
        dst[out2] = src_hi[l2];
        out1 += 1;
        out2 += 1;
    }
    while (lo != 0) {
        const l1 = base.ctzNonZero32(lo);
        lo &= lo - 1;
        dst[out1] = src[l1];
        out1 += 1;
    }
    while (hi != 0) {
        const l2 = base.ctzNonZero32(hi);
        hi &= hi - 1;
        dst[out2] = src_hi[l2];
        out2 += 1;
    }
    output.* += cnt;
}

// 2-chain parallel branchless 64-element qword compaction (overhang <= 1).
// Requires dst_remaining >= cnt + 1 and (!in_place or src_cursor - output >= 64).
pub inline fn compress64Parallel(comptime T: type, src: [*]const T, dst: [*]T, output: *usize, bits64: u64, cnt: usize) void {
    const lo32: u32 = @truncate(bits64);
    const hi32: u32 = @truncate(bits64 >> 32);
    if (lo32 == 0) {
        compress32Branchless(T, src + 32, dst, output, hi32);
        return;
    }
    if (hi32 == 0) {
        compress32Branchless(T, src, dst, output, lo32);
        return;
    }
    const c_lo: usize = @popCount(lo32);
    const first_hi = base.ctzNonZero32(hi32);
    const v_first = src[32 + first_hi];
    var m1 = lo32;
    var m2 = hi32 & (hi32 - 1);
    var out1 = output.*;
    const join_idx = out1 + c_lo;
    var out2 = join_idx + 1;
    var i: usize = 0;
    while (i < 32) : (i += 4) {
        inline for (0..4) |k| {
            dst[out1] = src[i + k];
            stepCompress32(&m1, &out1);
            dst[out2] = src[32 + i + k];
            stepCompress32(&m2, &out2);
        }
    }
    dst[join_idx] = v_first;
    output.* += cnt;
}

pub inline fn expand8Branchless(comptime T: type, src: [*]const T, dst: [*]T, input: *usize, output: *usize, byte: u8, fill: T) void {
    const fill_u: u64 = @bitCast(fill);
    var b: u32 = @as(u32, byte) << 24;
    var inp = input.*;
    const out = output.* - 8;
    inline for (0..8) |k| {
        const val_u: u64 = @bitCast(src[inp - 1]);
        dst[out + (7 - k)] = @bitCast(stepExpand64(&b, &inp, val_u, fill_u));
    }
    input.* = inp;
    output.* = out;
}

pub inline fn expand32Branchless(comptime T: type, src: [*]const T, dst: [*]T, input: *usize, output: *usize, bits: u32, fill: T) void {
    const fill_u: u64 = @bitCast(fill);
    var b = bits;
    var inp = input.*;
    var out = output.*;
    var i: usize = 0;
    while (i < 32) : (i += 8) {
        out -= 8;
        inline for (0..8) |k| {
            const val_u: u64 = @bitCast(src[inp - 1]);
            dst[out + (7 - k)] = @bitCast(stepExpand64(&b, &inp, val_u, fill_u));
        }
    }
    input.* = inp;
    output.* = out;
}

pub inline fn expand64Parallel(comptime T: type, src: [*]const T, dst: [*]T, input: *usize, output: *usize, bits64: u64, fill: T) void {
    const fill_u: u64 = @bitCast(fill);
    var b_hi: u32 = @truncate(bits64 >> 32);
    var b_lo: u32 = @truncate(bits64);
    const c_hi: usize = @popCount(b_hi);
    var inp_hi = input.*;
    var inp_lo = inp_hi - c_hi;
    var out_hi = output.*;
    var out_lo = out_hi - 32;
    var i: usize = 0;
    while (i < 32) : (i += 4) {
        out_hi -= 4;
        out_lo -= 4;
        inline for (0..4) |k| {
            const vh: u64 = @bitCast(src[inp_hi - 1]);
            dst[out_hi + (3 - k)] = @bitCast(stepExpand64(&b_hi, &inp_hi, vh, fill_u));
            const vl: u64 = @bitCast(src[inp_lo - 1]);
            dst[out_lo + (3 - k)] = @bitCast(stepExpand64(&b_lo, &inp_lo, vl, fill_u));
        }
    }
    input.* = inp_lo;
    output.* = out_lo;
}
