//! Sub-vector tails, single-vector epilogue loops, and partial-capacity stoppers for wide filterInto.
const std = @import("std");
const blocks = @import("../block.zig");
const avx2 = @import("../intrinsics/x86_avx2.zig");
const compact_bytes = @import("compact_bytes.zig");
const compact_word = @import("compact_word_x86.zig");
const compact_qword = @import("compact_qword_x86.zig");
const prim = @import("filter_wide_prim_x86.zig");

const PackedFilterResult = prim.PackedFilterResult;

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
    if (rem_cap == 0) return .{ .consumed = consumed + prim.ctzNonZero(bits), .written = written };

    switch (@sizeOf(T)) {
        8 => {
            const arr: [4]T = prim.packQwords(T, values, bits);
            prim.copySmallPrefix(T, 4, dst.ptr + written, &arr, rem_cap);
            const perm = compact_bytes.permutations[@as(u8, @truncate(bits))];
            const next_lane: usize = @as(u8, @truncate(perm >> @as(u6, @intCast(8 * rem_cap))));
            return .{ .consumed = consumed + next_lane, .written = dst.len };
        },
        4 => {
            const arr: [8]T = prim.packDwords(T, values, bits);
            prim.copySmallPrefix(T, 8, dst.ptr + written, &arr, rem_cap);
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
                const arr: [8]T = prim.packWords8(T, v_lo, lo_bits);
                prim.copySmallPrefix(T, 8, dst.ptr + written, &arr, rem_cap);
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
            if (cap == 0) return .{ .consumed = consumed + 8 + prim.ctzNonZero(hi_bits), .written = dst.len };
            const arr: [8]T = prim.packWords8(T, v_hi, hi_bits);
            prim.copySmallPrefix(T, 8, dst.ptr + w, &arr, cap);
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
        const lane = prim.ctzNonZero(bits);
        const src_off = if (overlap == 0 or lane < half_width) lane else lane - overlap;
        return .{ .consumed = consumed + src_off, .written = written };
    }
    switch (@sizeOf(T)) {
        4 => {
            const arr: [4]T = @bitCast(avx2.shuffleBytes128(@bitCast(values), prim.dword4_pack_controls[bits]));
            prim.copySmallPrefix(T, 4, dst.ptr + written, &arr, rem_cap);
            const perm = compact_bytes.permutations[@as(u8, @truncate(bits))];
            const lane: usize = @as(u8, @truncate(perm >> @as(u6, @intCast(8 * rem_cap))));
            const src_off = if (overlap == 0 or lane < half_width) lane else lane - overlap;
            return .{ .consumed = consumed + src_off, .written = dst.len };
        },
        2 => {
            const b8: u8 = @truncate(bits);
            const arr: [8]T = prim.packWords8(T, values, b8);
            prim.copySmallPrefix(T, 8, dst.ptr + written, &arr, rem_cap);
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
                const bits = prim.maskBitsFull(T, predicate(D, v4).lanes) & 3;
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
            const bits = prim.maskBitsFull(T, predicate(D, v4).lanes) & 0b1011;
            if (bits == 0) return .{ .consumed = src.len, .written = written };
            const count: usize = @popCount(bits);
            const rem_cap = dst.len - written;
            if (rem_cap >= count) {
                written += compact_qword.storeBits(T, dst[written..], v4, bits);
                return .{ .consumed = src.len, .written = written };
            }
            if (rem_cap == 0) {
                const lane = prim.ctzNonZero(bits);
                return .{ .consumed = consumed + (if (lane == 3) @as(usize, 2) else lane), .written = written };
            }
            const arr: [4]T = prim.packQwords(T, v4, bits);
            prim.copySmallPrefix(T, 4, dst.ptr + written, &arr, rem_cap);
            const perm = compact_bytes.permutations[@as(u8, @truncate(bits))];
            const lane: usize = @as(u8, @truncate(perm >> @as(u6, @intCast(8 * rem_cap))));
            return .{ .consumed = consumed + (if (lane == 3) @as(usize, 2) else lane), .written = dst.len };
        },
        4 => {
            const Half = blocks.Block(T, .{ .fixed = 4 });
            if (rem >= 4) {
                const v = Half.load(src[consumed..]);
                const bits = prim.maskBitsHalf(T, predicate(Half, v).lanes);
                if (bits == 0xf) {
                    const rem_cap = dst.len - written;
                    if (rem_cap < 4) {
                        @branchHint(.unlikely);
                        prim.copySmallPrefix(T, 4, dst.ptr + written, src.ptr + consumed, rem_cap);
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
                    prim.storeDword4Exact(T, dst.ptr + written, v, bits, count);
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
            const bits = prim.maskBitsHalf(T, predicate(Half, v4).lanes) & keep_mask;
            if (bits == 0) return .{ .consumed = src.len, .written = written };
            const count: usize = @popCount(bits);
            if (dst.len - written < count) {
                @branchHint(.unlikely);
                return finishPartialHalf(T, dst, consumed, written, bits, v4, 2, overlap);
            }
            prim.storeDword4Exact(T, dst.ptr + written, v4, bits, count);
            return .{ .consumed = src.len, .written = written + count };
        },
        2 => {
            const Half = blocks.Block(T, .{ .fixed = 8 });
            if (rem >= 8) {
                const v = Half.load(src[consumed..]);
                const bits = prim.maskBitsHalf(T, predicate(Half, v).lanes);
                if (bits == 0xff) {
                    const rem_cap = dst.len - written;
                    if (rem_cap < 8) {
                        @branchHint(.unlikely);
                        prim.copySmallPrefix(T, 8, dst.ptr + written, src.ptr + consumed, rem_cap);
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
                const bits = prim.maskBitsHalf(T, predicate(Half, v8).lanes) & keep_mask;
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
            const bits = prim.maskBitsHalf(T, predicate(Half, v8).lanes) & keep_mask;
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

pub noinline fn filterTailCold(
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
pub inline fn finishSingleBlocks(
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
            const bits = prim.maskBitsFull(T, predicate(D, values).lanes);
            if (bits == 0xffff) {
                const rem_cap = dst.len - written;
                if (rem_cap < 16) {
                    @branchHint(.unlikely);
                    prim.copySmallPrefix(T, 16, dst.ptr + written, src.ptr + consumed, rem_cap);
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
            const bits = prim.maskBitsFull(T, predicate(D, values).lanes);
            const count: usize = @popCount(bits);
            if (dst.len - written < count) {
                @branchHint(.unlikely);
                return finishPartialBlock(T, dst, consumed, written, bits, values);
            }
            written += prim.storeBlockMasked(T, dst.ptr + written, values, bits);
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
