const std = @import("std");
const builtin = @import("builtin");
const blocks = @import("../block.zig");
const avx2 = @import("../intrinsics/x86_avx2.zig");
const compact_bytes = @import("compact_bytes.zig");
const compact_word = @import("compact_word_x86.zig");
const compact_qword = @import("compact_qword_x86.zig");
const find_x86 = @import("find_x86.zig");
const bulk = @import("filter_wide_bulk_x86.zig");

const Bytes16 = @Vector(16, u8);
const Bytes32 = @Vector(32, u8);
const Dwords = @Vector(8, i32);
const Qwords = @Vector(4, i64);

const has_bmi = std.Target.x86.featureSetHas(builtin.cpu.features, .bmi);

// LLVM lowers the packed pair as two scalar registers without stack struct temporaries.
pub const PackedFilterResult = packed struct { consumed: usize, written: usize };

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    const is_wide = T == u16 or T == i16 or T == u32 or T == i32 or T == f32 or T == u64 or T == i64 or T == f64;
    return is_wide and lanes == 32 / @sizeOf(T) and
        builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
        std.Target.x86.featureSetHasAll(builtin.cpu.features, &.{ .avx2, .popcnt });
}

inline fn ctzNonZero(bits: u32) usize {
    if (comptime has_bmi) return @as(usize, @ctz(bits));
    // Plain x86-64 BSF avoids LLVM emitting rep bsf (decoded as BMI1 tzcnt).
    return asm ("bsfl %[bits], %[idx]"
        : [idx] "=r" (-> u32),
        : [bits] "r" (bits),
    );
}

inline fn scalarBits(comptime U: type, bits: U) U {
    return asm (""
        : [out] "=r" (-> U),
        : [in] "0" (bits),
    );
}

inline fn pmovmskb128(v: Bytes16) u32 {
    return @extern(*const fn (Bytes16) callconv(.c) u32, .{ .name = "llvm.x86.sse2.pmovmskb.128" })(v);
}

inline fn pmovmskb256(v: Bytes32) u32 {
    return @extern(*const fn (Bytes32) callconv(.c) u32, .{ .name = "llvm.x86.avx2.pmovmskb" })(v);
}

inline fn packsswb128(a: @Vector(8, i16), b: @Vector(8, i16)) @Vector(16, i8) {
    return @extern(*const fn (@Vector(8, i16), @Vector(8, i16)) callconv(.c) @Vector(16, i8), .{ .name = "llvm.x86.sse2.packsswb.128" })(a, b);
}

inline fn packsswb256(a: @Vector(16, i16), b: @Vector(16, i16)) @Vector(32, i8) {
    return @extern(*const fn (@Vector(16, i16), @Vector(16, i16)) callconv(.c) @Vector(32, i8), .{ .name = "llvm.x86.avx2.packsswb" })(a, b);
}

inline fn movmskps128(v: @Vector(4, f32)) u32 {
    return @extern(*const fn (@Vector(4, f32)) callconv(.c) u32, .{ .name = "llvm.x86.sse.movmsk.ps" })(v);
}

inline fn movmskps256(v: @Vector(8, f32)) u32 {
    return @extern(*const fn (@Vector(8, f32)) callconv(.c) u32, .{ .name = "llvm.x86.avx.movmsk.ps.256" })(v);
}

inline fn movmskpd256(v: @Vector(4, f64)) u32 {
    return @extern(*const fn (@Vector(4, f64)) callconv(.c) u32, .{ .name = "llvm.x86.avx.movmsk.pd.256" })(v);
}

inline fn maskstoreDwords(comptime T: type, dst: [*]T, mask: Dwords, value: Dwords) void {
    @extern(*const fn ([*]T, Dwords, Dwords) callconv(.c) void, .{
        .name = "llvm.x86.avx2.maskstore.d.256",
    })(dst, mask, value);
}

inline fn maskstoreQwords(comptime T: type, dst: [*]T, mask: Qwords, value: Qwords) void {
    @extern(*const fn ([*]T, Qwords, Qwords) callconv(.c) void, .{
        .name = "llvm.x86.avx2.maskstore.q.256",
    })(dst, mask, value);
}

pub inline fn maskBitsFull(comptime T: type, selected: @Vector(32 / @sizeOf(T), bool)) u32 {
    return switch (@sizeOf(T)) {
        8 => blk: {
            const raw = @select(u64, selected, @as(@Vector(4, u64), @splat(~@as(u64, 0))), @as(@Vector(4, u64), @splat(0)));
            break :blk scalarBits(u32, movmskpd256(@bitCast(raw)));
        },
        4 => blk: {
            const raw = @select(u32, selected, @as(@Vector(8, u32), @splat(~@as(u32, 0))), @as(@Vector(8, u32), @splat(0)));
            break :blk scalarBits(u32, movmskps256(@bitCast(raw)));
        },
        2 => scalarBits(u32, @as(u16, @bitCast(selected))),
        else => unreachable,
    };
}

inline fn maskBitsHalf(comptime T: type, selected: @Vector(16 / @sizeOf(T), bool)) u32 {
    return switch (@sizeOf(T)) {
        4 => blk: {
            const raw = @select(u32, selected, @as(@Vector(4, u32), @splat(~@as(u32, 0))), @as(@Vector(4, u32), @splat(0)));
            break :blk scalarBits(u32, movmskps128(@bitCast(raw)));
        },
        2 => blk: {
            const raw = @select(i16, selected, @as(@Vector(8, i16), @splat(-1)), @as(@Vector(8, i16), @splat(0)));
            break :blk scalarBits(u32, pmovmskb128(@bitCast(packsswb128(raw, @splat(0)))));
        },
        else => unreachable,
    };
}

// Pack two 16-lane 16-bit masks into one 32-bit bitmask via VPACKSSWB + VPMOVMSKB:
// bits 0..7 = m0 lo8, bits 8..15 = m1 lo8, bits 16..23 = m0 hi8, bits 24..31 = m1 hi8.
pub inline fn maskPair16(m0: @Vector(16, bool), m1: @Vector(16, bool)) u32 {
    const s0 = @select(i16, m0, @as(@Vector(16, i16), @splat(-1)), @as(@Vector(16, i16), @splat(0)));
    const s1 = @select(i16, m1, @as(@Vector(16, i16), @splat(-1)), @as(@Vector(16, i16), @splat(0)));
    return scalarBits(u32, pmovmskb256(@bitCast(packsswb256(s0, s1))));
}

inline fn maskBytesFull(comptime T: type, selected: @Vector(32 / @sizeOf(T), bool)) u32 {
    if (comptime @sizeOf(T) == 2) {
        const raw = @select(u16, selected, @as(@Vector(16, u16), @splat(0xffff)), @as(@Vector(16, u16), @splat(0)));
        return scalarBits(u32, pmovmskb256(@bitCast(raw)));
    }
    return maskBitsFull(T, selected);
}

inline fn allBytesFull(comptime T: type) comptime_int {
    return switch (@sizeOf(T)) {
        8 => 0xf,
        4 => 0xff,
        2 => 0xffff_ffff,
        else => unreachable,
    };
}

// Dual-purpose 32-byte VPERMD + VPMASKMOVD controls for 8-lane 32-bit compaction.
// Low 3 bits hold source lane (VPERMD); bit 31 marks the written prefix (VPMASKMOVD).
pub const dword_controls: [256]Dwords align(64) = blk: {
    @setEvalBranchQuota(30_000);
    var table: [256]Dwords = @splat(@splat(0));
    for (&table, 0..) |*row, bits| {
        var rank: usize = 0;
        for (0..8) |lane| {
            if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
                row[rank] = @bitCast(@as(u32, @intCast(lane)) | 0x8000_0000);
                rank += 1;
            }
        }
    }
    break :blk table;
};

// Dual-purpose 32-byte VPERMD + VPMASKMOVQ controls for 4-lane 64-bit compaction (512 bytes).
pub const qword_controls: [16]Dwords align(64) = blk: {
    var table: [16]Dwords = @splat(@splat(0));
    for (&table, 0..) |*row, bits| {
        var rank: usize = 0;
        for (0..4) |lane| {
            if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
                row[2 * rank] = @bitCast(@as(u32, @intCast(2 * lane)) | 0x8000_0000);
                row[2 * rank + 1] = @bitCast(@as(u32, @intCast(2 * lane + 1)) | 0x8000_0000);
                rank += 1;
            }
        }
    }
    break :blk table;
};

// Prefix masks for flushing pre-packed vectors with zero YMM spills or branches.
const first_n_dwords: [9]Dwords align(64) = blk: {
    var table: [9]Dwords = @splat(@splat(0));
    for (&table, 0..) |*row, n| {
        for (0..n) |i| row[i] = -1;
    }
    break :blk table;
};

const first_n_qwords: [5]Qwords align(64) = blk: {
    var table: [5]Qwords = @splat(@splat(0));
    for (&table, 0..) |*row, n| {
        for (0..n) |i| row[i] = -1;
    }
    break :blk table;
};

// 16-byte VPSHUFB controls for exact overlapping 4-lane 32-bit stores.
const dword4_overlap_controls: [16]Bytes16 align(64) = blk: {
    var table: [16]Bytes16 = undefined;
    for (&table, 0..) |*row, bits| {
        var sel: [4]u8 = @splat(0);
        var count: usize = 0;
        for (0..4) |lane| {
            if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
                sel[count] = @intCast(lane);
                count += 1;
            }
        }
        var bytes: [16]u8 = @splat(0x80);
        if (count >= 2) {
            const slots = [4]u8{ sel[0], sel[1], sel[count - 2], sel[count - 1] };
            for (slots, 0..) |src_lane, dst_lane| {
                for (0..4) |b| bytes[4 * dst_lane + b] = @intCast(4 * src_lane + b);
            }
        } else if (count == 1) {
            for (0..4) |b| bytes[b] = @intCast(4 * sel[0] + b);
        }
        row.* = bytes;
    }
    break :blk table;
};

// 16-byte VPSHUFB controls for dense 4-lane 32-bit compaction (used on partial stops).
const dword4_pack_controls: [16]Bytes16 align(64) = blk: {
    var table: [16]Bytes16 = undefined;
    for (&table, 0..) |*row, bits| {
        var bytes: [16]u8 = @splat(0x80);
        var rank: usize = 0;
        for (0..4) |lane| {
            if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
                for (0..4) |b| bytes[4 * rank + b] = @intCast(4 * lane + b);
                rank += 1;
            }
        }
        row.* = bytes;
    }
    break :blk table;
};

pub inline fn packDwords(comptime T: type, value: @Vector(8, T), bits: u32) @Vector(8, T) {
    return @bitCast(avx2.permuteDwords(@bitCast(value), dword_controls[bits]));
}

pub inline fn packQwords(comptime T: type, value: @Vector(4, T), bits: u32) @Vector(4, T) {
    return @bitCast(avx2.permuteDwords(@bitCast(value), qword_controls[bits]));
}

pub inline fn packWords8(comptime T: type, value: @Vector(8, T), bits: u8) @Vector(8, T) {
    return @bitCast(avx2.shuffleBytes128(@bitCast(value), compact_word.compress8_controls[bits]));
}

pub inline fn storePackedExact(comptime T: type, dst: [*]T, packed_vec: @Vector(32 / @sizeOf(T), T), count: usize) void {
    switch (@sizeOf(T)) {
        4 => maskstoreDwords(T, dst, first_n_dwords[count], @bitCast(packed_vec)),
        8 => maskstoreQwords(T, dst, first_n_qwords[count], @bitCast(packed_vec)),
        else => unreachable,
    }
}

pub inline fn storeBlockMasked(comptime T: type, dst: [*]T, value: @Vector(32 / @sizeOf(T), T), bits: u32) usize {
    const count: usize = @popCount(bits);
    if (comptime @sizeOf(T) == 4) {
        const ctrl = dword_controls[bits];
        maskstoreDwords(T, dst, ctrl, avx2.permuteDwords(@bitCast(value), ctrl));
    } else {
        const ctrl = qword_controls[bits];
        maskstoreQwords(T, dst, @bitCast(ctrl), @bitCast(avx2.permuteDwords(@bitCast(value), ctrl)));
    }
    return count;
}

// Exact-prefix copy for n < max_elems elements (n * @sizeOf(T) < 32). Never touches outside [0..n).
inline fn copySmallPrefix(comptime T: type, comptime max_elems: usize, dst: [*]T, src: [*]const T, n: usize) void {
    const elem_size = @sizeOf(T);
    const bytes = n * elem_size;
    if (bytes == 0) return;
    const d: [*]u8 = @ptrCast(dst);
    const s: [*]const u8 = @ptrCast(src);
    if (comptime (max_elems - 1) * elem_size >= 16) {
        if (bytes >= 16) {
            const last = bytes - 16;
            d[0..16].* = s[0..16].*;
            d[last..][0..16].* = s[last..][0..16].*;
            return;
        }
    }
    if (comptime (max_elems - 1) * elem_size >= 8) {
        if (bytes >= 8) {
            const last = bytes - 8;
            d[0..8].* = s[0..8].*;
            d[last..][0..8].* = s[last..][0..8].*;
            return;
        }
    }
    if (comptime elem_size <= 4 and (max_elems - 1) * elem_size >= 4) {
        if (bytes >= 4) {
            const last = bytes - 4;
            d[0..4].* = s[0..4].*;
            d[last..][0..4].* = s[last..][0..4].*;
            return;
        }
    }
    if (comptime elem_size == 2) {
        d[0..2].* = s[0..2].*;
    }
}

// Exact-prefix copy for arbitrary element count n. Never touches outside [0..n).
pub inline fn copyExact(comptime T: type, dst: [*]T, src: [*]const T, n: usize) void {
    if (n == 0) return;
    const elem_size = @sizeOf(T);
    const bytes = n * elem_size;
    const d: [*]u8 = @ptrCast(dst);
    const s: [*]const u8 = @ptrCast(src);
    if (bytes >= 32) {
        var off: usize = 0;
        while (off + 64 < bytes) : (off += 64) {
            d[off..][0..32].* = s[off..][0..32].*;
            d[off + 32 ..][0..32].* = s[off + 32 ..][0..32].*;
        }
        while (off + 32 < bytes) : (off += 32) {
            d[off..][0..32].* = s[off..][0..32].*;
        }
        const last = bytes - 32;
        d[last..][0..32].* = s[last..][0..32].*;
        return;
    }
    copySmallPrefix(T, 32 / elem_size, dst, src, n);
}

inline fn storeDword4Exact(comptime T: type, dst: [*]T, value: @Vector(4, T), bits: u32, count: usize) void {
    std.debug.assert(bits != 0 and count >= 1 and count <= 4);
    const packed_bytes = avx2.shuffleBytes128(@bitCast(value), dword4_overlap_controls[bits]);
    if (count >= 2) {
        const lanes64: @Vector(2, f64) = @bitCast(packed_bytes);
        @as(*align(@alignOf(T)) f64, @ptrCast(dst)).* = lanes64[0];
        @as(*align(@alignOf(T)) f64, @ptrCast(dst + (count - 2))).* = lanes64[1];
    } else {
        const dwords: @Vector(4, u32) = @bitCast(packed_bytes);
        @as(*align(@alignOf(T)) u32, @ptrCast(dst)).* = dwords[0];
    }
}

// Cold path: capacity ran out inside a full vector block whose lanes and bitmask are already known.
noinline fn finishPartialBlock(
    comptime T: type,
    dst: []T,
    consumed: usize,
    written: usize,
    bits: u32,
    values: @Vector(32 / @sizeOf(T), T),
) PackedFilterResult {
    std.debug.assert(bits != 0 and dst.len - written < @popCount(bits));
    const rem_cap = dst.len - written;
    if (rem_cap == 0) return .{ .consumed = consumed + ctzNonZero(bits), .written = written };

    switch (@sizeOf(T)) {
        8 => {
            const arr: [4]T = packQwords(T, values, bits);
            copySmallPrefix(T, 4, dst.ptr + written, &arr, rem_cap);
            const perm = compact_bytes.permutations[@as(u8, @truncate(bits))];
            const next_lane: usize = @as(u8, @truncate(perm >> @as(u6, @intCast(8 * rem_cap))));
            return .{ .consumed = consumed + next_lane, .written = dst.len };
        },
        4 => {
            const arr: [8]T = packDwords(T, values, bits);
            copySmallPrefix(T, 8, dst.ptr + written, &arr, rem_cap);
            const perm = compact_bytes.permutations[@as(u8, @truncate(bits))];
            const next_lane: usize = @as(u8, @truncate(perm >> @as(u6, @intCast(8 * rem_cap))));
            return .{ .consumed = consumed + next_lane, .written = dst.len };
        },
        2 => {
            const lo_bits: u8 = @truncate(bits);
            const hi_bits: u8 = @truncate(bits >> 8);
            const lo_cnt: usize = @popCount(lo_bits);
            const v_lo = std.simd.extract(values, 0, 8);
            const v_hi = std.simd.extract(values, 8, 8);
            if (rem_cap < lo_cnt) {
                const arr: [8]T = packWords8(T, v_lo, lo_bits);
                copySmallPrefix(T, 8, dst.ptr + written, &arr, rem_cap);
                const perm = compact_bytes.permutations[lo_bits];
                const next_lane: usize = @as(u8, @truncate(perm >> @as(u6, @intCast(8 * rem_cap))));
                return .{ .consumed = consumed + next_lane, .written = dst.len };
            }
            var w = written;
            var cap = rem_cap;
            if (lo_cnt != 0) {
                w += compact_word.store(T, 8, dst[w..], v_lo, lo_bits);
                cap -= lo_cnt;
            }
            if (cap == 0) return .{ .consumed = consumed + 8 + ctzNonZero(hi_bits), .written = dst.len };
            const arr: [8]T = packWords8(T, v_hi, hi_bits);
            copySmallPrefix(T, 8, dst.ptr + w, &arr, cap);
            const perm = compact_bytes.permutations[hi_bits];
            const next_lane: usize = 8 + @as(usize, @as(u8, @truncate(perm >> @as(u6, @intCast(8 * cap)))));
            return .{ .consumed = consumed + next_lane, .written = dst.len };
        },
        else => unreachable,
    }
}

// Cold path: capacity ran out inside a half-width XMM block (4x32 or 8x16).
noinline fn finishPartialHalf(
    comptime T: type,
    dst: []T,
    consumed: usize,
    written: usize,
    bits: u32,
    values: @Vector(16 / @sizeOf(T), T),
    comptime half_width: usize,
    overlap: usize,
) PackedFilterResult {
    const rem_cap = dst.len - written;
    if (rem_cap == 0) {
        const lane = ctzNonZero(bits);
        const src_off = if (overlap == 0 or lane < half_width) lane else lane - overlap;
        return .{ .consumed = consumed + src_off, .written = written };
    }
    switch (@sizeOf(T)) {
        4 => {
            const arr: [4]T = @bitCast(avx2.shuffleBytes128(@bitCast(values), dword4_pack_controls[bits]));
            copySmallPrefix(T, 4, dst.ptr + written, &arr, rem_cap);
            const perm = compact_bytes.permutations[@as(u8, @truncate(bits))];
            const lane: usize = @as(u8, @truncate(perm >> @as(u6, @intCast(8 * rem_cap))));
            const src_off = if (overlap == 0 or lane < half_width) lane else lane - overlap;
            return .{ .consumed = consumed + src_off, .written = dst.len };
        },
        2 => {
            const b8: u8 = @truncate(bits);
            const arr: [8]T = packWords8(T, values, b8);
            copySmallPrefix(T, 8, dst.ptr + written, &arr, rem_cap);
            const perm = compact_bytes.permutations[b8];
            const lane: usize = @as(u8, @truncate(perm >> @as(u6, @intCast(8 * rem_cap))));
            const src_off = if (overlap == 0 or lane < half_width) lane else lane - overlap;
            return .{ .consumed = consumed + src_off, .written = dst.len };
        },
        else => unreachable,
    }
}

inline fn appendOne(comptime T: type, value: T, dst: []T, consumed: usize, written: usize, comptime predicate: anytype) PackedFilterResult {
    const S = blocks.Block(T, .{ .fixed = 1 });
    if (predicate(S, S.splat(value)).any()) {
        if (written < dst.len) {
            dst[written] = value;
            return .{ .consumed = consumed + 1, .written = written + 1 };
        }
        return .{ .consumed = consumed, .written = written };
    }
    return .{ .consumed = consumed + 1, .written = written };
}

// Tail for 0 <= src.len - consumed < 32 / @sizeOf(T). Strictly in-bounds on both src and dst.
inline fn filterTail(
    comptime T: type,
    src: []const T,
    dst: []T,
    consumed_in: usize,
    written_in: usize,
    comptime predicate: anytype,
) PackedFilterResult {
    var consumed = consumed_in;
    var written = written_in;
    var rem = src.len - consumed;
    if (rem == 0) return .{ .consumed = consumed, .written = written };
    if (rem == 1) return appendOne(T, src[consumed], dst, consumed, written, predicate);

    switch (@sizeOf(T)) {
        8 => {
            const Half = blocks.Block(T, .{ .fixed = 2 });
            const D = blocks.Block(T, .{ .fixed = 4 });
            if (rem == 2) {
                const v = Half.load(src[consumed..]);
                const v4 = std.simd.join(v, v);
                const bits = maskBitsFull(T, predicate(D, v4).lanes) & 3;
                if (bits == 0) return .{ .consumed = src.len, .written = written };
                if (bits == 3) {
                    const rem_cap = dst.len - written;
                    if (rem_cap >= 2) {
                        Half.store(dst[written..], v);
                        return .{ .consumed = src.len, .written = written + 2 };
                    }
                    if (rem_cap == 1) {
                        dst[written] = src[consumed];
                        return .{ .consumed = consumed + 1, .written = dst.len };
                    }
                    return .{ .consumed = consumed, .written = written };
                }
                const idx: usize = bits >> 1;
                if (written == dst.len) return .{ .consumed = consumed + idx, .written = written };
                dst[written] = src[consumed + idx];
                return .{ .consumed = src.len, .written = written + 1 };
            }
            const lo = Half.load(src[consumed..]);
            const hi = Half.load(src[consumed + 1 ..]);
            const v4 = std.simd.join(lo, hi);
            const bits = maskBitsFull(T, predicate(D, v4).lanes) & 0b1011;
            if (bits == 0) return .{ .consumed = src.len, .written = written };
            const count: usize = @popCount(bits);
            const rem_cap = dst.len - written;
            if (rem_cap >= count) {
                written += compact_qword.storeBits(T, dst[written..], v4, bits);
                return .{ .consumed = src.len, .written = written };
            }
            if (rem_cap == 0) {
                const lane = ctzNonZero(bits);
                return .{ .consumed = consumed + (if (lane == 3) @as(usize, 2) else lane), .written = written };
            }
            const arr: [4]T = packQwords(T, v4, bits);
            copySmallPrefix(T, 4, dst.ptr + written, &arr, rem_cap);
            const perm = compact_bytes.permutations[@as(u8, @truncate(bits))];
            const lane: usize = @as(u8, @truncate(perm >> @as(u6, @intCast(8 * rem_cap))));
            return .{ .consumed = consumed + (if (lane == 3) @as(usize, 2) else lane), .written = dst.len };
        },
        4 => {
            const Half = blocks.Block(T, .{ .fixed = 4 });
            if (rem >= 4) {
                const v = Half.load(src[consumed..]);
                const bits = maskBitsHalf(T, predicate(Half, v).lanes);
                if (bits == 0xf) {
                    const rem_cap = dst.len - written;
                    if (rem_cap < 4) {
                        @branchHint(.unlikely);
                        copySmallPrefix(T, 4, dst.ptr + written, src.ptr + consumed, rem_cap);
                        return .{ .consumed = consumed + rem_cap, .written = dst.len };
                    }
                    Half.store(dst[written..], v);
                    written += 4;
                } else if (bits != 0) {
                    const count: usize = @popCount(bits);
                    if (dst.len - written < count) {
                        @branchHint(.unlikely);
                        return finishPartialHalf(T, dst, consumed, written, bits, v, 4, 0);
                    }
                    storeDword4Exact(T, dst.ptr + written, v, bits, count);
                    written += count;
                }
                consumed += 4;
                rem -= 4;
                if (rem == 0) return .{ .consumed = consumed, .written = written };
                if (rem == 1) return appendOne(T, src[consumed], dst, consumed, written, predicate);
            }
            const Pair = blocks.Block(T, .{ .fixed = 2 });
            const lo = Pair.load(src[consumed..]);
            const hi = Pair.load(src[consumed + rem - 2 ..]);
            const v4 = std.simd.join(lo, hi);
            const overlap: usize = 4 - rem;
            const keep_mask: u32 = if (rem == 2) 0b0011 else 0b1011;
            const bits = maskBitsHalf(T, predicate(Half, v4).lanes) & keep_mask;
            if (bits == 0) return .{ .consumed = src.len, .written = written };
            const count: usize = @popCount(bits);
            if (dst.len - written < count) {
                @branchHint(.unlikely);
                return finishPartialHalf(T, dst, consumed, written, bits, v4, 2, overlap);
            }
            storeDword4Exact(T, dst.ptr + written, v4, bits, count);
            return .{ .consumed = src.len, .written = written + count };
        },
        2 => {
            const Half = blocks.Block(T, .{ .fixed = 8 });
            if (rem >= 8) {
                const v = Half.load(src[consumed..]);
                const bits = maskBitsHalf(T, predicate(Half, v).lanes);
                if (bits == 0xff) {
                    const rem_cap = dst.len - written;
                    if (rem_cap < 8) {
                        @branchHint(.unlikely);
                        copySmallPrefix(T, 8, dst.ptr + written, src.ptr + consumed, rem_cap);
                        return .{ .consumed = consumed + rem_cap, .written = dst.len };
                    }
                    Half.store(dst[written..], v);
                    written += 8;
                } else if (bits != 0) {
                    const count: usize = @popCount(bits);
                    if (dst.len - written < count) {
                        @branchHint(.unlikely);
                        return finishPartialHalf(T, dst, consumed, written, bits, v, 8, 0);
                    }
                    written += compact_word.store(T, 8, dst[written..], v, @truncate(bits));
                }
                consumed += 8;
                rem -= 8;
                if (rem == 0) return .{ .consumed = consumed, .written = written };
                if (rem == 1) return appendOne(T, src[consumed], dst, consumed, written, predicate);
            }
            if (rem >= 4) {
                const Quad = blocks.Block(T, .{ .fixed = 4 });
                const lo = Quad.load(src[consumed..]);
                const hi = Quad.load(src[consumed + rem - 4 ..]);
                const v8 = std.simd.join(lo, hi);
                const overlap: usize = 8 - rem;
                const keep_mask: u32 = 0x0f | ((@as(u32, 0xf0) << @as(u5, @intCast(overlap))) & 0xf0);
                const bits = maskBitsHalf(T, predicate(Half, v8).lanes) & keep_mask;
                if (bits == 0) return .{ .consumed = src.len, .written = written };
                const count: usize = @popCount(bits);
                if (dst.len - written < count) {
                    @branchHint(.unlikely);
                    return finishPartialHalf(T, dst, consumed, written, bits, v8, 4, overlap);
                }
                written += compact_word.store(T, 8, dst[written..], v8, @truncate(bits));
                return .{ .consumed = src.len, .written = written };
            }
            const Pair = blocks.Block(T, .{ .fixed = 2 });
            const lo = Pair.load(src[consumed..]);
            const hi = Pair.load(src[consumed + rem - 2 ..]);
            const v4 = std.simd.join(lo, hi);
            const v8 = std.simd.join(v4, v4);
            const overlap: usize = 4 - rem;
            const keep_mask: u32 = if (rem == 2) 0b0011 else 0b1011;
            const bits = maskBitsHalf(T, predicate(Half, v8).lanes) & keep_mask;
            if (bits == 0) return .{ .consumed = src.len, .written = written };
            const count: usize = @popCount(bits);
            if (dst.len - written < count) {
                @branchHint(.unlikely);
                return finishPartialHalf(T, dst, consumed, written, bits, v8, 2, overlap);
            }
            written += compact_word.store(T, 8, dst[written..], v8, @truncate(bits));
            return .{ .consumed = src.len, .written = written };
        },
        else => unreachable,
    }
}

noinline fn filterTailCold(
    comptime T: type,
    src: []const T,
    dst: []T,
    consumed: usize,
    written: usize,
    comptime predicate: anytype,
) PackedFilterResult {
    return filterTail(T, src, dst, consumed, written, predicate);
}

// Branchless exact single-vector loop + tail (used for short slices and bulk epilogues).
inline fn finishSingleBlocks(
    comptime T: type,
    src: []const T,
    dst: []T,
    consumed_in: usize,
    written_in: usize,
    comptime predicate: anytype,
) PackedFilterResult {
    const N = 32 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    var consumed = consumed_in;
    var written = written_in;

    if (comptime @sizeOf(T) == 2) {
        while (src.len - consumed >= 16) : (consumed += 16) {
            const values = D.load(src[consumed..]);
            const bits = maskBitsFull(T, predicate(D, values).lanes);
            if (bits == 0xffff) {
                const rem_cap = dst.len - written;
                if (rem_cap < 16) {
                    @branchHint(.unlikely);
                    copySmallPrefix(T, 16, dst.ptr + written, src.ptr + consumed, rem_cap);
                    return .{ .consumed = consumed + rem_cap, .written = dst.len };
                }
                D.store(dst[written..], values);
                written += 16;
            } else if (bits != 0) {
                const count: usize = @popCount(bits);
                if (dst.len - written < count) {
                    @branchHint(.unlikely);
                    return finishPartialBlock(T, dst, consumed, written, bits, values);
                }
                written += compact_word.store(T, 16, dst[written..], values, @truncate(bits));
            }
        }
    } else {
        while (src.len - consumed >= N) : (consumed += N) {
            const values = D.load(src[consumed..]);
            const bits = maskBitsFull(T, predicate(D, values).lanes);
            const count: usize = @popCount(bits);
            if (dst.len - written < count) {
                @branchHint(.unlikely);
                return finishPartialBlock(T, dst, consumed, written, bits, values);
            }
            written += storeBlockMasked(T, dst.ptr + written, values, bits);
        }
    }
    return filterTail(T, src, dst, consumed, written, predicate);
}

pub noinline fn finishSingleBlocksCold(
    comptime T: type,
    src: []const T,
    dst: []T,
    consumed: usize,
    written: usize,
    comptime predicate: anytype,
) PackedFilterResult {
    return finishSingleBlocks(T, src, dst, consumed, written, predicate);
}

noinline fn findFirstAtCapCold(comptime T: type, src: []const T, start: usize, written: usize, comptime predicate: anytype) PackedFilterResult {
    const rest = src[start..];
    const found = find_x86.findFirst(T, rest, predicate) orelse rest.len;
    return .{ .consumed = start + found, .written = written };
}

// Skip consecutive all-dropped 4-vector batches (128 bytes/iter) using vector OR.
inline fn skipDroppedBatches(
    comptime T: type,
    src: []const T,
    start: usize,
    comptime predicate: anytype,
) usize {
    const N = 32 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const width = 4 * N;
    var offset = start;
    while (src.len - offset >= width) : (offset += width) {
        const m0 = predicate(D, D.load(src[offset..])).lanes;
        const m1 = predicate(D, D.load(src[offset + N ..])).lanes;
        const m2 = predicate(D, D.load(src[offset + 2 * N ..])).lanes;
        const m3 = predicate(D, D.load(src[offset + 3 * N ..])).lanes;
        if (maskBytesFull(T, (m0 | m1) | (m2 | m3)) != 0) break;
    }
    return offset;
}

// Single-fallthrough entry: one finishSingleBlocks/filterTail copy, zero batch-0 reload,
// and tail-calls into noinline bulk engines for long mixed runs.
pub inline fn filter(comptime T: type, src: []const T, dst: []T, comptime predicate: anytype) PackedFilterResult {
    const N = 32 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const width = 4 * N;
    const all_bytes = allBytesFull(T);

    if (dst.len == 0) {
        @branchHint(.unlikely);
        if (src.len >= N) {
            const b0 = maskBitsFull(T, predicate(D, D.load(src)).lanes);
            if (b0 != 0) return .{ .consumed = ctzNonZero(b0), .written = 0 };
            if (src.len == N) return .{ .consumed = N, .written = 0 };
            return findFirstAtCapCold(T, src, N, 0, predicate);
        }
        return filterTailCold(T, src, dst, 0, 0, predicate);
    }

    var consumed: usize = 0;
    var written: usize = 0;

    if (src.len >= width) {
        if (dst.len >= width) {
            const limit = @min(src.len, dst.len);
            while (limit - consumed >= width) : (consumed += width) {
                const v0 = D.load(src[consumed..]);
                const v1 = D.load(src[consumed + N ..]);
                const v2 = D.load(src[consumed + 2 * N ..]);
                const v3 = D.load(src[consumed + 3 * N ..]);
                const m0 = predicate(D, v0).lanes;
                const m1 = predicate(D, v1).lanes;
                const m2 = predicate(D, v2).lanes;
                const m3 = predicate(D, v3).lanes;
                if (maskBytesFull(T, (m0 & m1) & (m2 & m3)) != all_bytes) {
                    written = consumed;
                    if (maskBytesFull(T, (m0 | m1) | (m2 | m3)) == 0) {
                        consumed = skipDroppedBatches(T, src, consumed + width, predicate);
                        if (src.len - consumed >= 3 * width and dst.len - written >= 2 * width) {
                            const d0 = D.load(src[consumed..]);
                            const d1 = D.load(src[consumed + N ..]);
                            const d2 = D.load(src[consumed + 2 * N ..]);
                            const d3 = D.load(src[consumed + 3 * N ..]);
                            const dm0 = predicate(D, d0).lanes;
                            const dm1 = predicate(D, d1).lanes;
                            const dm2 = predicate(D, d2).lanes;
                            const dm3 = predicate(D, d3).lanes;
                            const added = bulk.commitLoadedBatch(T, dst, written, d0, d1, d2, d3, dm0, dm1, dm2, dm3);
                            return bulk.callBulkEngine(T, src, dst, consumed + width, written + added, added, predicate);
                        }
                        break;
                    }
                    const added = bulk.commitLoadedBatch(T, dst, written, v0, v1, v2, v3, m0, m1, m2, m3);
                    consumed += width;
                    written += added;
                    if (src.len - consumed >= 2 * width and dst.len - written >= 2 * width) {
                        return bulk.callBulkEngine(T, src, dst, consumed, written, added, predicate);
                    }
                    if (consumed == src.len) return .{ .consumed = consumed, .written = written };
                    break;
                }
                D.store(dst[consumed..], v0);
                D.store(dst[consumed + N ..], v1);
                D.store(dst[consumed + 2 * N ..], v2);
                D.store(dst[consumed + 3 * N ..], v3);
            } else {
                written = consumed;
                if (written == dst.len and consumed < src.len) {
                    return findFirstAtCapCold(T, src, consumed, written, predicate);
                }
            }
        } else {
            const b0 = maskBitsFull(T, predicate(D, D.load(src)).lanes);
            if (b0 == 0) consumed = skipDroppedBatches(T, src, N, predicate);
        }
    }

    return finishSingleBlocks(T, src, dst, consumed, written, predicate);
}
