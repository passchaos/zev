//! Pure SSE2 (x86-64 baseline, no SSSE3/POPCNT/BMI) compaction, suffix-expansion,
//! bitmask, popcount, and exact-prefix primitives.
const std = @import("std");
const builtin = @import("builtin");
const compact_bytes = @import("compact_bytes.zig");
const tbl = @import("compact_baseline_tables.zig");
pub const qword = @import("compact_baseline_qword.zig");

pub const Bytes16 = @Vector(16, u8);
pub const Qwords2 = tbl.Qwords2;
pub const Dwords4 = tbl.Dwords4;
pub const Words8 = tbl.Words8;

const is_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const has_sse2 = is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
const has_ssse3 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3);

pub const enabled = has_sse2 and !has_ssse3;

pub fn supportedType(comptime T: type) bool {
    if (!enabled) return false;
    return switch (T) {
        u8, i8, u16, i16, u32, i32, f32, u64, i64, f64 => true,
        else => false,
    };
}

pub inline fn scalarBits(comptime U: type, bits: U) U {
    return asm (""
        : [out] "=r" (-> U),
        : [in] "0" (bits),
    );
}

// Plain x86-64 BSF avoids LLVM emitting `rep bsf` (decoded as BMI1 tzcnt).
pub inline fn ctzNonZero32(bits: u32) usize {
    return asm ("bsfl %[bits], %[idx]"
        : [idx] "=r" (-> u32),
        : [bits] "r" (bits),
    );
}

pub inline fn ctzNonZero64(bits: u64) usize {
    return asm ("bsfq %[bits], %[idx]"
        : [idx] "=r" (-> u64),
        : [bits] "r" (bits),
    );
}

pub inline fn pmovmskb128(v: Bytes16) u32 {
    return @extern(*const fn (Bytes16) callconv(.c) u32, .{ .name = "llvm.x86.sse2.pmovmskb.128" })(v);
}

pub inline fn packsswb128(a: @Vector(8, i16), b: @Vector(8, i16)) @Vector(16, i8) {
    return @extern(*const fn (@Vector(8, i16), @Vector(8, i16)) callconv(.c) @Vector(16, i8), .{ .name = "llvm.x86.sse2.packsswb.128" })(a, b);
}

pub inline fn movmskps128(v: @Vector(4, f32)) u32 {
    return @extern(*const fn (@Vector(4, f32)) callconv(.c) u32, .{ .name = "llvm.x86.sse.movmsk.ps" })(v);
}

pub inline fn movmskpd128(v: @Vector(2, f64)) u32 {
    return @extern(*const fn (@Vector(2, f64)) callconv(.c) u32, .{ .name = "llvm.x86.sse2.movmsk.pd" })(v);
}

pub inline fn psadbw128(a: Bytes16, b: Bytes16) Qwords2 {
    return @extern(*const fn (Bytes16, Bytes16) callconv(.c) Qwords2, .{ .name = "llvm.x86.sse2.psad.bw" })(a, b);
}

pub inline fn pop2(b: u2) usize {
    return @as(usize, b) - @as(usize, b >> 1);
}

pub inline fn pop4(b: u4) usize {
    return tbl.pop4_lut[b];
}

pub inline fn pop8(b: u8) usize {
    return compact_bytes.counts[b];
}

pub inline fn pop16(b: u16) usize {
    return pop8(@truncate(b)) + pop8(@truncate(b >> 8));
}

inline fn selectBits(comptime V: type, mask: V, a: V, b: V) V {
    return (a & mask) | (b & ~mask);
}

inline fn pair64(a: u64, b: u64) Qwords2 {
    const fa: f64 = @bitCast(a);
    const fb: f64 = @bitCast(b);
    return @bitCast(@Vector(2, f64){ fa, fb });
}

// ---------------------------------------------------------------------------
// Unmasked 16-byte SSE2 compaction & suffix-expansion kernels (u8/u16/u32)
// ---------------------------------------------------------------------------

pub inline fn storeOverhang(comptime T: type) comptime_int {
    return switch (@sizeOf(T)) {
        1 => 8,
        2 => 4,
        4 => 4,
        8 => 1,
        else => unreachable,
    };
}

pub inline fn compressDwords4(comptime T: type, value: @Vector(4, T), bits: u4) @Vector(4, T) {
    const row = &tbl.dword4_compact[bits];
    const v: Dwords4 = @bitCast(value);
    const v_s1 = @shuffle(u32, v, undefined, [4]i32{ 1, 2, 3, 0 });
    const s1 = selectBits(Dwords4, row.c1, v_s1, v);
    const s1_s2 = @shuffle(u32, s1, undefined, [4]i32{ 2, 3, 0, 1 });
    return @bitCast(selectBits(Dwords4, row.c2, s1_s2, s1));
}

pub inline fn storeWords8Unmasked(comptime T: type, dst: [*]T, value: @Vector(8, T), bits: u8) usize {
    const lo4: u4 = @truncate(bits);
    const hi4: u4 = @truncate(bits >> 4);
    const r_lo = &tbl.word4_compact[lo4];
    const r_hi = &tbl.word4_compact[hi4];
    const v: Words8 = @bitCast(value);
    const v_s1 = @shuffle(u16, v, undefined, [8]i32{ 1, 2, 3, 0, 5, 6, 7, 4 });
    const s1 = selectBits(Words8, @bitCast(pair64(r_lo.c1, r_hi.c1)), v_s1, v);
    const s1_s2 = @shuffle(u16, s1, undefined, [8]i32{ 2, 3, 0, 1, 6, 7, 4, 5 });
    const grouped: @Vector(2, f64) = @bitCast(selectBits(Words8, @bitCast(pair64(r_lo.c2, r_hi.c2)), s1_s2, s1));
    const c_lo = pop4(lo4);
    @as(*align(2) f64, @ptrCast(dst)).* = grouped[0];
    @as(*align(2) f64, @ptrCast(dst + c_lo)).* = grouped[1];
    return c_lo + pop4(hi4);
}

pub inline fn storeBytes16Unmasked(comptime T: type, dst: [*]T, value: @Vector(16, T), bits: u16) usize {
    const lo8: u8 = @truncate(bits);
    const hi8: u8 = @truncate(bits >> 8);
    const r_lo = &tbl.byte8_compact[lo8];
    const r_hi = &tbl.byte8_compact[hi8];
    const v: Qwords2 = @bitCast(value);
    const s1 = selectBits(Qwords2, pair64(r_lo.c1, r_hi.c1), v >> @splat(8), v);
    const s2 = selectBits(Qwords2, pair64(r_lo.c2, r_hi.c2), s1 >> @splat(16), s1);
    const res: @Vector(2, f64) = @bitCast(selectBits(Qwords2, pair64(r_lo.c3, r_hi.c3), s2 >> @splat(32), s2));
    const c_lo: usize = @intCast(r_lo.count);
    const d: [*]u8 = @ptrCast(dst);
    @as(*align(1) f64, @ptrCast(d)).* = res[0];
    @as(*align(1) f64, @ptrCast(d + c_lo)).* = res[1];
    return c_lo + @as(usize, @intCast(r_hi.count));
}

pub inline fn storeBytes8Unmasked(comptime T: type, dst: [*]T, value: @Vector(8, T), bits: u8) usize {
    const r = &tbl.byte8_compact[bits];
    const v: u64 = @bitCast(value);
    const s1 = ((v >> 8) & r.c1) | (v & ~r.c1);
    const s2 = ((s1 >> 16) & r.c2) | (s1 & ~r.c2);
    const res = ((s2 >> 32) & r.c3) | (s2 & ~r.c3);
    @as(*align(1) u64, @ptrCast(dst)).* = res;
    return @intCast(r.count);
}

pub inline fn storeVecUnmasked(comptime T: type, dst: [*]T, value: @Vector(16 / @sizeOf(T), T), bits: u32) usize {
    return switch (@sizeOf(T)) {
        1 => storeBytes16Unmasked(T, dst, value, @truncate(bits)),
        2 => storeWords8Unmasked(T, dst, value, @truncate(bits)),
        4 => blk: {
            const b: u4 = @truncate(bits);
            dst[0..4].* = compressDwords4(T, value, b);
            break :blk pop4(b);
        },
        8 => blk: {
            var m: u32 = bits;
            var out: usize = 0;
            const s: [2]T = value;
            dst[out] = s[0];
            qword.stepCompress32(&m, &out);
            dst[out] = s[1];
            qword.stepCompress32(&m, &out);
            break :blk out;
        },
        else => unreachable,
    };
}

pub inline fn expandSuffixDwords4(comptime T: type, value: @Vector(4, T), bits: u4, fill: T) @Vector(4, T) {
    const row = &tbl.dword4_expand[bits];
    const v: Dwords4 = @bitCast(value);
    const f: Dwords4 = @bitCast(@as(@Vector(4, T), @splat(fill)));
    const v_s2 = @shuffle(u32, v, undefined, [4]i32{ 2, 3, 0, 1 });
    const s1 = selectBits(Dwords4, row.e2, v_s2, v);
    const s1_s1 = @shuffle(u32, s1, undefined, [4]i32{ 1, 2, 3, 0 });
    const s2 = selectBits(Dwords4, row.e1, s1_s1, s1);
    return @bitCast(selectBits(Dwords4, row.lanes, s2, f));
}

pub inline fn expandSuffixWords8(comptime T: type, lo_vals: @Vector(4, T), hi_vals: @Vector(4, T), bits: u8, fill: T) @Vector(8, T) {
    const r_lo = &tbl.word4_expand[@as(u4, @truncate(bits))];
    const r_hi = &tbl.word4_expand[@as(u4, @truncate(bits >> 4))];
    const lo_f: f64 = @bitCast(lo_vals);
    const hi_f: f64 = @bitCast(hi_vals);
    const v: Words8 = @bitCast(@Vector(2, f64){ lo_f, hi_f });
    const f: Words8 = @bitCast(@as(@Vector(8, T), @splat(fill)));
    const v_s2 = @shuffle(u16, v, undefined, [8]i32{ 2, 3, 0, 1, 6, 7, 4, 5 });
    const s1 = selectBits(Words8, @bitCast(pair64(r_lo.e2, r_hi.e2)), v_s2, v);
    const s1_s1 = @shuffle(u16, s1, undefined, [8]i32{ 1, 2, 3, 0, 5, 6, 7, 4 });
    const s2 = selectBits(Words8, @bitCast(pair64(r_lo.e1, r_hi.e1)), s1_s1, s1);
    return @bitCast(selectBits(Words8, @bitCast(pair64(r_lo.lanes, r_hi.lanes)), s2, f));
}

pub inline fn expandSuffixBytes16(comptime T: type, lo_vals: u64, hi_vals: u64, lo8: u8, hi8: u8, fill: T) @Vector(16, T) {
    const r_lo = &tbl.byte8_expand[lo8];
    const r_hi = &tbl.byte8_expand[hi8];
    const v = pair64(lo_vals, hi_vals);
    const f: Qwords2 = @bitCast(@as(@Vector(16, T), @splat(fill)));
    const s1 = selectBits(Qwords2, pair64(r_lo.e4, r_hi.e4), v >> @splat(32), v);
    const s2 = selectBits(Qwords2, pair64(r_lo.e2, r_hi.e2), s1 >> @splat(16), s1);
    const s3 = selectBits(Qwords2, pair64(r_lo.e1, r_hi.e1), s2 >> @splat(8), s2);
    return @bitCast(selectBits(Qwords2, pair64(r_lo.lanes, r_hi.lanes), s3, f));
}

pub inline fn expandSuffixBytes8(comptime T: type, values: u64, bits: u8, fill: T) @Vector(8, T) {
    const r = &tbl.byte8_expand[bits];
    const f: u64 = @bitCast(@as(@Vector(8, T), @splat(fill)));
    const s1 = ((values >> 32) & r.e4) | (values & ~r.e4);
    const s2 = ((s1 >> 16) & r.e2) | (s1 & ~r.e2);
    const s3 = ((s2 >> 8) & r.e1) | (s2 & ~r.e1);
    return @bitCast((s3 & r.lanes) | (f & ~r.lanes));
}

pub inline fn copyExactUpTo64(comptime T: type, dst: [*]T, src: [*]const T, n: usize) void {
    if (n == 0) return;
    const byte_n = n * @sizeOf(T);
    const d: [*]u8 = @ptrCast(dst);
    const s: [*]const u8 = @ptrCast(src);
    if (byte_n >= 32) {
        const last = byte_n - 32;
        @as(*align(1) Bytes16, @ptrCast(d)).* = @as(*align(1) const Bytes16, @ptrCast(s)).*;
        @as(*align(1) Bytes16, @ptrCast(d + 16)).* = @as(*align(1) const Bytes16, @ptrCast(s + 16)).*;
        @as(*align(1) Bytes16, @ptrCast(d + last)).* = @as(*align(1) const Bytes16, @ptrCast(s + last)).*;
        @as(*align(1) Bytes16, @ptrCast(d + last + 16)).* = @as(*align(1) const Bytes16, @ptrCast(s + last + 16)).*;
        return;
    }
    if (byte_n >= 16) {
        const last = byte_n - 16;
        @as(*align(1) Bytes16, @ptrCast(d)).* = @as(*align(1) const Bytes16, @ptrCast(s)).*;
        @as(*align(1) Bytes16, @ptrCast(d + last)).* = @as(*align(1) const Bytes16, @ptrCast(s + last)).*;
        return;
    }
    if (byte_n >= 8) {
        @as(*align(1) u64, @ptrCast(d)).* = @as(*align(1) const u64, @ptrCast(s)).*;
        @as(*align(1) u64, @ptrCast(d + (byte_n - 8))).* = @as(*align(1) const u64, @ptrCast(s + (byte_n - 8))).*;
        return;
    }
    if (comptime @sizeOf(T) <= 4) if (byte_n >= 4) {
        @as(*align(1) u32, @ptrCast(d)).* = @as(*align(1) const u32, @ptrCast(s)).*;
        @as(*align(1) u32, @ptrCast(d + (byte_n - 4))).* = @as(*align(1) const u32, @ptrCast(s + (byte_n - 4))).*;
        return;
    };
    if (comptime @sizeOf(T) <= 2) if (byte_n >= 2) {
        @as(*align(1) u16, @ptrCast(d)).* = @as(*align(1) const u16, @ptrCast(s)).*;
        @as(*align(1) u16, @ptrCast(d + (byte_n - 2))).* = @as(*align(1) const u16, @ptrCast(s + (byte_n - 2))).*;
        return;
    };
    if (comptime @sizeOf(T) == 1) d[0] = s[0];
}

pub inline fn storeVecExact(comptime T: type, dst: [*]T, value: @Vector(16 / @sizeOf(T), T), bits: u32) usize {
    if (comptime @sizeOf(T) == 8) {
        const s: [2]T = value;
        var w: usize = 0;
        if ((bits & 1) != 0) {
            dst[w] = s[0];
            w += 1;
        }
        if ((bits & 2) != 0) {
            dst[w] = s[1];
            w += 1;
        }
        return w;
    }
    const N = 16 / @sizeOf(T);
    var tmp: [N + storeOverhang(T)]T align(16) = undefined;
    const count = storeVecUnmasked(T, &tmp, value, bits);
    copyExactUpTo64(T, dst, &tmp, count);
    return count;
}

pub inline fn readSmallBytes(src: [*]const u8, count: usize) u64 {
    if (count >= 4) {
        const lo: u64 = @as(*align(1) const u32, @ptrCast(src)).*;
        const hi: u64 = @as(*align(1) const u32, @ptrCast(src + (count - 4))).*;
        return lo | (hi << @intCast((count - 4) * 8));
    }
    if (count >= 2) {
        const lo: u64 = @as(*align(1) const u16, @ptrCast(src)).*;
        const hi: u64 = @as(*align(1) const u16, @ptrCast(src + (count - 2))).*;
        return lo | (hi << @intCast((count - 2) * 8));
    }
    return src[0];
}
