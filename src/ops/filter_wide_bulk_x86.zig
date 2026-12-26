const std = @import("std");
const blocks = @import("../block.zig");
const compact_word = @import("compact_word_x86.zig");
const prim = @import("filter_wide_prim_x86.zig");
const tails = @import("filter_wide_tails_x86.zig");

const PackedFilterResult = prim.PackedFilterResult;

// Dense lookahead bulk loop for 32-bit and 64-bit:
// - Pre-packs vectors on load -> ZERO mask packing/unpacking, 4 popcnts (not 5).
// - Uses VPMASKMOV* with first_n_* tables for rare/final exact flush -> ZERO calls, ZERO YMM spills, ZERO stack frame.
// - Uses dst_safe pointer check -> 1 instruction capacity guard.
noinline fn filterBulkDenseWide(
    comptime T: type,
    src: []const T,
    dst: []T,
    consumed_in: usize,
    written_in: usize,
    comptime predicate: anytype,
) PackedFilterResult {
    const N = 32 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const width = 4 * N;

    var src_cur = src.ptr + consumed_in;
    const src_limit = src.ptr + (src.len - 2 * width);
    var dst_cur = dst.ptr + written_in;
    const dst_end = dst.ptr + dst.len;
    const dst_safe = if (dst.len >= 2 * width) dst_end - 2 * width else dst.ptr;

    var cur_p0: D.V = undefined;
    var cur_p1: D.V = undefined;
    var cur_p2: D.V = undefined;
    var cur_p3: D.V = undefined;
    var cur_c0: usize = undefined;
    var cur_c1: usize = undefined;
    var cur_c2: usize = undefined;
    var cur_c3: usize = undefined;
    var cur_cnt: usize = undefined;

    {
        const v0 = D.load(src_cur[0..N]);
        const v1 = D.load((src_cur + N)[0..N]);
        const v2 = D.load((src_cur + 2 * N)[0..N]);
        const v3 = D.load((src_cur + 3 * N)[0..N]);
        const b0 = prim.maskBitsFull(T, predicate(D, v0).lanes);
        const b1 = prim.maskBitsFull(T, predicate(D, v1).lanes);
        const b2 = prim.maskBitsFull(T, predicate(D, v2).lanes);
        const b3 = prim.maskBitsFull(T, predicate(D, v3).lanes);
        cur_p0 = if (comptime @sizeOf(T) == 4) prim.packDwords(T, v0, b0) else prim.packQwords(T, v0, b0);
        cur_p1 = if (comptime @sizeOf(T) == 4) prim.packDwords(T, v1, b1) else prim.packQwords(T, v1, b1);
        cur_p2 = if (comptime @sizeOf(T) == 4) prim.packDwords(T, v2, b2) else prim.packQwords(T, v2, b2);
        cur_p3 = if (comptime @sizeOf(T) == 4) prim.packDwords(T, v3, b3) else prim.packQwords(T, v3, b3);
        cur_c0 = @popCount(b0);
        cur_c1 = @popCount(b1);
        cur_c2 = @popCount(b2);
        cur_c3 = @popCount(b3);
        cur_cnt = cur_c0 + cur_c1 + cur_c2 + cur_c3;
    }

    if (dst.len >= 2 * width) {
        while (@intFromPtr(src_cur) <= @intFromPtr(src_limit) and @intFromPtr(dst_cur) <= @intFromPtr(dst_safe)) {
            const nxt_ptr = src_cur + width;
            const nv0 = D.load(nxt_ptr[0..N]);
            const nv1 = D.load((nxt_ptr + N)[0..N]);
            const nv2 = D.load((nxt_ptr + 2 * N)[0..N]);
            const nv3 = D.load((nxt_ptr + 3 * N)[0..N]);
            const nb0 = prim.maskBitsFull(T, predicate(D, nv0).lanes);
            const nb1 = prim.maskBitsFull(T, predicate(D, nv1).lanes);
            const nb2 = prim.maskBitsFull(T, predicate(D, nv2).lanes);
            const nb3 = prim.maskBitsFull(T, predicate(D, nv3).lanes);
            const np0 = if (comptime @sizeOf(T) == 4) prim.packDwords(T, nv0, nb0) else prim.packQwords(T, nv0, nb0);
            const np1 = if (comptime @sizeOf(T) == 4) prim.packDwords(T, nv1, nb1) else prim.packQwords(T, nv1, nb1);
            const np2 = if (comptime @sizeOf(T) == 4) prim.packDwords(T, nv2, nb2) else prim.packQwords(T, nv2, nb2);
            const np3 = if (comptime @sizeOf(T) == 4) prim.packDwords(T, nv3, nb3) else prim.packQwords(T, nv3, nb3);
            const nc0: usize = @popCount(nb0);
            const nc1: usize = @popCount(nb1);
            const nc2: usize = @popCount(nb2);
            const nc3: usize = @popCount(nb3);
            const nxt_cnt = nc0 + nc1 + nc2 + nc3;

            if (nxt_cnt >= N) {
                const o1 = cur_c0;
                const o2 = o1 + cur_c1;
                const o3 = o2 + cur_c2;
                D.store(dst_cur[0..N], cur_p0);
                D.store((dst_cur + o1)[0..N], cur_p1);
                D.store((dst_cur + o2)[0..N], cur_p2);
                D.store((dst_cur + o3)[0..N], cur_p3);
                dst_cur += cur_cnt;
            } else if (cur_cnt != 0) {
                @branchHint(.unlikely);
                const o1 = cur_c0;
                const o2 = o1 + cur_c1;
                const o3 = o2 + cur_c2;
                prim.storePackedExact(T, dst_cur, cur_p0, cur_c0);
                prim.storePackedExact(T, dst_cur + o1, cur_p1, cur_c1);
                prim.storePackedExact(T, dst_cur + o2, cur_p2, cur_c2);
                prim.storePackedExact(T, dst_cur + o3, cur_p3, cur_c3);
                dst_cur += cur_cnt;
            }

            cur_p0 = np0;
            cur_p1 = np1;
            cur_p2 = np2;
            cur_p3 = np3;
            cur_c0 = nc0;
            cur_c1 = nc1;
            cur_c2 = nc2;
            cur_c3 = nc3;
            cur_cnt = nxt_cnt;
            src_cur = nxt_ptr;
        }
    }

    const rem_cap = (@intFromPtr(dst_end) - @intFromPtr(dst_cur)) / @sizeOf(T);
    if (cur_cnt <= rem_cap) {
        if (cur_cnt != 0) {
            const o1 = cur_c0;
            const o2 = o1 + cur_c1;
            const o3 = o2 + cur_c2;
            prim.storePackedExact(T, dst_cur, cur_p0, cur_c0);
            prim.storePackedExact(T, dst_cur + o1, cur_p1, cur_c1);
            prim.storePackedExact(T, dst_cur + o2, cur_p2, cur_c2);
            prim.storePackedExact(T, dst_cur + o3, cur_p3, cur_c3);
            dst_cur += cur_cnt;
        }
        src_cur += width;
    }

    const c = (@intFromPtr(src_cur) - @intFromPtr(src.ptr)) / @sizeOf(T);
    const w = (@intFromPtr(dst_cur) - @intFromPtr(dst.ptr)) / @sizeOf(T);
    return tails.finishSingleBlocksCold(T, src, dst, c, w, predicate);
}

inline fn storeWordBatchUnmasked(
    comptime T: type,
    out_ptr: [*]T,
    v0: @Vector(16, T),
    v1: @Vector(16, T),
    v2: @Vector(16, T),
    v3: @Vector(16, T),
    p01: u32,
    p23: u32,
) void {
    const Half = blocks.Block(T, .{ .fixed = 8 });
    var pos: usize = 0;
    const b0_lo: u8 = @truncate(p01);
    const b1_lo: u8 = @truncate(p01 >> 8);
    const b0_hi: u8 = @truncate(p01 >> 16);
    const b1_hi: u8 = @truncate(p01 >> 24);
    const b2_lo: u8 = @truncate(p23);
    const b3_lo: u8 = @truncate(p23 >> 8);
    const b2_hi: u8 = @truncate(p23 >> 16);
    const b3_hi: u8 = @truncate(p23 >> 24);

    Half.store((out_ptr + pos)[0..8], prim.packWords8(T, std.simd.extract(v0, 0, 8), b0_lo));
    pos += @popCount(b0_lo);
    Half.store((out_ptr + pos)[0..8], prim.packWords8(T, std.simd.extract(v0, 8, 8), b0_hi));
    pos += @popCount(b0_hi);

    Half.store((out_ptr + pos)[0..8], prim.packWords8(T, std.simd.extract(v1, 0, 8), b1_lo));
    pos += @popCount(b1_lo);
    Half.store((out_ptr + pos)[0..8], prim.packWords8(T, std.simd.extract(v1, 8, 8), b1_hi));
    pos += @popCount(b1_hi);

    Half.store((out_ptr + pos)[0..8], prim.packWords8(T, std.simd.extract(v2, 0, 8), b2_lo));
    pos += @popCount(b2_lo);
    Half.store((out_ptr + pos)[0..8], prim.packWords8(T, std.simd.extract(v2, 8, 8), b2_hi));
    pos += @popCount(b2_hi);

    Half.store((out_ptr + pos)[0..8], prim.packWords8(T, std.simd.extract(v3, 0, 8), b3_lo));
    pos += @popCount(b3_lo);
    Half.store((out_ptr + pos)[0..8], prim.packWords8(T, std.simd.extract(v3, 8, 8), b3_hi));
}

noinline fn storeWordBatchExactCold(
    comptime T: type,
    dst_ptr: [*]T,
    v0: @Vector(16, T),
    v1: @Vector(16, T),
    v2: @Vector(16, T),
    v3: @Vector(16, T),
    p01: u32,
    p23: u32,
    total_count: usize,
) void {
    if (total_count == 0) return;
    var tmp: [64 + 8]T align(32) = undefined;
    storeWordBatchUnmasked(T, &tmp, v0, v1, v2, v3, p01, p23);
    prim.copyExact(T, dst_ptr, &tmp, total_count);
}

// Dense lookahead bulk loop for 16-bit (u16/i16): uses VPACKSSWB+VPMOVMSKB mask pairs
// and direct 16-byte VPSHUFB+VMOVDQU stores into dst when nxt_cnt >= 8.
noinline fn filterBulkDenseWord(
    comptime T: type,
    src: []const T,
    dst: []T,
    consumed_in: usize,
    written_in: usize,
    comptime predicate: anytype,
) PackedFilterResult {
    const D = blocks.Block(T, .{ .fixed = 16 });
    const width = 64;

    var src_cur = src.ptr + consumed_in;
    const src_limit = src.ptr + (src.len - 2 * width);
    var dst_cur = dst.ptr + written_in;
    const dst_end = dst.ptr + dst.len;
    const dst_safe = if (dst.len >= 2 * width) dst_end - 2 * width else dst.ptr;

    var cur_v0 = D.load(src_cur[0..16]);
    var cur_v1 = D.load((src_cur + 16)[0..16]);
    var cur_v2 = D.load((src_cur + 32)[0..16]);
    var cur_v3 = D.load((src_cur + 48)[0..16]);
    var cur_p01 = prim.maskPair16(predicate(D, cur_v0).lanes, predicate(D, cur_v1).lanes);
    var cur_p23 = prim.maskPair16(predicate(D, cur_v2).lanes, predicate(D, cur_v3).lanes);
    var cur_cnt: usize = @popCount(@as(u64, cur_p01) | (@as(u64, cur_p23) << 32));

    if (dst.len >= 2 * width) {
        while (@intFromPtr(src_cur) <= @intFromPtr(src_limit) and @intFromPtr(dst_cur) <= @intFromPtr(dst_safe)) {
            const nxt_ptr = src_cur + width;
            const nxt_v0 = D.load(nxt_ptr[0..16]);
            const nxt_v1 = D.load((nxt_ptr + 16)[0..16]);
            const nxt_v2 = D.load((nxt_ptr + 32)[0..16]);
            const nxt_v3 = D.load((nxt_ptr + 48)[0..16]);
            const nxt_p01 = prim.maskPair16(predicate(D, nxt_v0).lanes, predicate(D, nxt_v1).lanes);
            const nxt_p23 = prim.maskPair16(predicate(D, nxt_v2).lanes, predicate(D, nxt_v3).lanes);
            const nxt_cnt: usize = @popCount(@as(u64, nxt_p01) | (@as(u64, nxt_p23) << 32));

            if (nxt_cnt >= 8) {
                storeWordBatchUnmasked(T, dst_cur, cur_v0, cur_v1, cur_v2, cur_v3, cur_p01, cur_p23);
                dst_cur += cur_cnt;
            } else if (cur_cnt != 0) {
                @branchHint(.unlikely);
                storeWordBatchExactCold(T, dst_cur, cur_v0, cur_v1, cur_v2, cur_v3, cur_p01, cur_p23, cur_cnt);
                dst_cur += cur_cnt;
            }

            cur_v0 = nxt_v0;
            cur_v1 = nxt_v1;
            cur_v2 = nxt_v2;
            cur_v3 = nxt_v3;
            cur_p01 = nxt_p01;
            cur_p23 = nxt_p23;
            cur_cnt = nxt_cnt;
            src_cur = nxt_ptr;
        }
    }

    const rem_cap = (@intFromPtr(dst_end) - @intFromPtr(dst_cur)) / @sizeOf(T);
    if (cur_cnt <= rem_cap) {
        if (cur_cnt != 0) {
            storeWordBatchExactCold(T, dst_cur, cur_v0, cur_v1, cur_v2, cur_v3, cur_p01, cur_p23, cur_cnt);
            dst_cur += cur_cnt;
        }
        src_cur += width;
    }

    const c = (@intFromPtr(src_cur) - @intFromPtr(src.ptr)) / @sizeOf(T);
    const w = (@intFromPtr(dst_cur) - @intFromPtr(dst.ptr)) / @sizeOf(T);
    return tails.finishSingleBlocksCold(T, src, dst, c, w, predicate);
}

// Sparse bulk loop (5% selectivity): branchless unmasked stores into a 512B L1D staging buffer.
noinline fn filterBulkSparse(
    comptime T: type,
    src: []const T,
    dst: []T,
    consumed_in: usize,
    written_in: usize,
    comptime predicate: anytype,
) PackedFilterResult {
    const N = 32 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const width = 4 * N;
    const store_overhang: usize = if (@sizeOf(T) == 2) 8 else N;
    const stage_flush = 256 / @sizeOf(T);
    const stage_cap = stage_flush + width + store_overhang;
    const alias_shift = 1024 / @sizeOf(T);

    // Offset stage by +1024B when stack ASLR places it near the hot low-popcount control rows
    // modulo 4096 (prevents P-core 4K store-to-load aliasing at low selectivity).
    var stage_raw: [stage_cap + alias_shift]T align(32) = undefined;
    const ctrl0_addr: usize = switch (@sizeOf(T)) {
        8 => @intFromPtr(&prim.qword_controls[0]),
        4 => @intFromPtr(&prim.dword_controls[0]),
        2 => @intFromPtr(&compact_word.compress8_controls[0]),
        else => unreachable,
    };
    const page_dist = (@intFromPtr(&stage_raw) -% ctrl0_addr) & 0xfff;
    const stage_off: usize = if (page_dist < 512 or page_dist > 3584) alias_shift else 0;
    const stage: [*]T = @as([*]T, &stage_raw) + stage_off;
    var buf_len: usize = 0;
    var consumed = consumed_in;
    var written = written_in;

    while (src.len - consumed >= width) {
        if (buf_len >= stage_flush) {
            prim.copyExact(T, dst.ptr + written, stage, buf_len);
            written += buf_len;
            buf_len = 0;
        }
        if (dst.len - written < buf_len + width) {
            @branchHint(.unlikely);
            if (buf_len != 0) {
                prim.copyExact(T, dst.ptr + written, stage, buf_len);
                written += buf_len;
                buf_len = 0;
            }
            break;
        }

        const v0 = D.load(src[consumed..]);
        const v1 = D.load(src[consumed + N ..]);
        const v2 = D.load(src[consumed + 2 * N ..]);
        const v3 = D.load(src[consumed + 3 * N ..]);
        const m0 = predicate(D, v0).lanes;
        const m1 = predicate(D, v1).lanes;
        const m2 = predicate(D, v2).lanes;
        const m3 = predicate(D, v3).lanes;

        switch (@sizeOf(T)) {
            8 => {
                const b0 = prim.maskBitsFull(T, m0);
                const b1 = prim.maskBitsFull(T, m1);
                const b2 = prim.maskBitsFull(T, m2);
                const b3 = prim.maskBitsFull(T, m3);
                D.store((stage + buf_len)[0..4], prim.packQwords(T, v0, b0));
                buf_len += @popCount(b0);
                D.store((stage + buf_len)[0..4], prim.packQwords(T, v1, b1));
                buf_len += @popCount(b1);
                D.store((stage + buf_len)[0..4], prim.packQwords(T, v2, b2));
                buf_len += @popCount(b2);
                D.store((stage + buf_len)[0..4], prim.packQwords(T, v3, b3));
                buf_len += @popCount(b3);
            },
            4 => {
                const b0 = prim.maskBitsFull(T, m0);
                const b1 = prim.maskBitsFull(T, m1);
                const b2 = prim.maskBitsFull(T, m2);
                const b3 = prim.maskBitsFull(T, m3);
                D.store((stage + buf_len)[0..8], prim.packDwords(T, v0, b0));
                buf_len += @popCount(b0);
                D.store((stage + buf_len)[0..8], prim.packDwords(T, v1, b1));
                buf_len += @popCount(b1);
                D.store((stage + buf_len)[0..8], prim.packDwords(T, v2, b2));
                buf_len += @popCount(b2);
                D.store((stage + buf_len)[0..8], prim.packDwords(T, v3, b3));
                buf_len += @popCount(b3);
            },
            2 => {
                const p01 = prim.maskPair16(m0, m1);
                const p23 = prim.maskPair16(m2, m3);
                storeWordBatchUnmasked(T, stage + buf_len, v0, v1, v2, v3, p01, p23);
                buf_len += @popCount(@as(u64, p01) | (@as(u64, p23) << 32));
            },
            else => unreachable,
        }
        consumed += width;
    }

    if (buf_len != 0) {
        prim.copyExact(T, dst.ptr + written, stage, buf_len);
        written += buf_len;
    }
    return tails.finishSingleBlocksCold(T, src, dst, consumed, written, predicate);
}

// Commit an already-loaded, already-evaluated 4-vector mixed batch directly into dst
// (caller guarantees dst.len - written >= 4 * N) with zero reload and zero capacity checks.
pub inline fn commitLoadedBatch(
    comptime T: type,
    dst: []T,
    written_in: usize,
    v0: @Vector(32 / @sizeOf(T), T),
    v1: @Vector(32 / @sizeOf(T), T),
    v2: @Vector(32 / @sizeOf(T), T),
    v3: @Vector(32 / @sizeOf(T), T),
    m0: @Vector(32 / @sizeOf(T), bool),
    m1: @Vector(32 / @sizeOf(T), bool),
    m2: @Vector(32 / @sizeOf(T), bool),
    m3: @Vector(32 / @sizeOf(T), bool),
) usize {
    var w = written_in;
    if (comptime @sizeOf(T) == 2) {
        const p01 = prim.maskPair16(m0, m1);
        const p23 = prim.maskPair16(m2, m3);
        const b0: u16 = @as(u16, @as(u8, @truncate(p01))) | (@as(u16, @as(u8, @truncate(p01 >> 16))) << 8);
        const b1: u16 = @as(u16, @as(u8, @truncate(p01 >> 8))) | (@as(u16, @as(u8, @truncate(p01 >> 24))) << 8);
        const b2: u16 = @as(u16, @as(u8, @truncate(p23))) | (@as(u16, @as(u8, @truncate(p23 >> 16))) << 8);
        const b3: u16 = @as(u16, @as(u8, @truncate(p23 >> 8))) | (@as(u16, @as(u8, @truncate(p23 >> 24))) << 8);
        w += compact_word.store(T, 16, dst[w..], v0, b0);
        w += compact_word.store(T, 16, dst[w..], v1, b1);
        w += compact_word.store(T, 16, dst[w..], v2, b2);
        w += compact_word.store(T, 16, dst[w..], v3, b3);
    } else {
        w += prim.storeBlockMasked(T, dst.ptr + w, v0, prim.maskBitsFull(T, m0));
        w += prim.storeBlockMasked(T, dst.ptr + w, v1, prim.maskBitsFull(T, m1));
        w += prim.storeBlockMasked(T, dst.ptr + w, v2, prim.maskBitsFull(T, m2));
        w += prim.storeBlockMasked(T, dst.ptr + w, v3, prim.maskBitsFull(T, m3));
    }
    return w - written_in;
}

pub inline fn callBulkEngine(
    comptime T: type,
    src: []const T,
    dst: []T,
    consumed: usize,
    written: usize,
    batch_cnt: usize,
    comptime predicate: anytype,
) PackedFilterResult {
    const N = 32 / @sizeOf(T);
    const store_overhang: usize = if (@sizeOf(T) == 2) 8 else N;
    if (batch_cnt < store_overhang) {
        return filterBulkSparse(T, src, dst, consumed, written, predicate);
    }
    if (comptime @sizeOf(T) == 2) {
        return filterBulkDenseWord(T, src, dst, consumed, written, predicate);
    }
    return filterBulkDenseWide(T, src, dst, consumed, written, predicate);
}
