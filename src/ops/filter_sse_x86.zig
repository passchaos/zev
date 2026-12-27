//! Public x86-64 SSE4.2+POPCNT 128-bit `filterInto` façade, all-keep/all-drop
//! batch screening, and lookahead dense / alias-guarded sparse bulk engines.
const blocks = @import("../block.zig");
const compact_bytes = @import("compact_bytes.zig");
const compact_word = @import("compact_word_x86.zig");
const compact_wide = @import("compact_wide_x86.zig");
const compact_sse = @import("compact_sse_x86.zig");
const tails = @import("filter_sse_tails_x86.zig");

pub const PackedFilterResult = tails.PackedFilterResult;

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    const n16 = 16 / @sizeOf(T);
    return (lanes == n16 or (@import("builtin").cpu.arch == .aarch64 and lanes == 2 * n16)) and compact_sse.supported(T, n16);
}

inline fn skipDroppedBatches(comptime T: type, src: []const T, start: usize, comptime predicate: anytype) usize {
    const N = 16 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const width = 4 * N;
    var offset = start;
    while (src.len - offset >= width) : (offset += width) {
        const m0 = predicate(D, D.load(src[offset..])).lanes;
        const m1 = predicate(D, D.load(src[offset + N ..])).lanes;
        const m2 = predicate(D, D.load(src[offset + 2 * N ..])).lanes;
        const m3 = predicate(D, D.load(src[offset + 3 * N ..])).lanes;
        if (tails.maskBytes16(T, (m0 | m1) | (m2 | m3)) != 0) return offset;
    }
    return offset;
}

// High-selectivity lookahead bulk engine: writes branchless unmasked stores directly
// into dst whenever the already-evaluated next batch guarantees >= storeOverhang(T)
// kept elements (and dst headroom fits both batches), preserving strict exact-prefix writes.
noinline fn filterBulkDense(comptime T: type, src: []const T, dst: []T, consumed_in: usize, written_in: usize, comptime predicate: anytype) PackedFilterResult {
    const N = 16 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const width = 4 * N;
    const overhang = tails.storeOverhang(T);

    var src_cur = src.ptr + consumed_in;
    const src_limit = src.ptr + (src.len - 2 * width);
    var dst_cur = dst.ptr + written_in;
    const dst_end = dst.ptr + dst.len;
    const dst_safe = if (dst.len >= 2 * width) dst_end - 2 * width else dst.ptr;

    var cur_v0 = D.load(src_cur[0..N]);
    var cur_v1 = D.load((src_cur + N)[0..N]);
    var cur_v2 = D.load((src_cur + 2 * N)[0..N]);
    var cur_v3 = D.load((src_cur + 3 * N)[0..N]);
    var cur_masks = tails.packBatchMasks(T, predicate(D, cur_v0).lanes, predicate(D, cur_v1).lanes, predicate(D, cur_v2).lanes, predicate(D, cur_v3).lanes);
    var cur_cnt: usize = @popCount(cur_masks);

    if (dst.len >= 2 * width) {
        while (@intFromPtr(src_cur) <= @intFromPtr(src_limit) and @intFromPtr(dst_cur) <= @intFromPtr(dst_safe)) {
            const nxt_ptr = src_cur + width;
            const nv0 = D.load(nxt_ptr[0..N]);
            const nv1 = D.load((nxt_ptr + N)[0..N]);
            const nv2 = D.load((nxt_ptr + 2 * N)[0..N]);
            const nv3 = D.load((nxt_ptr + 3 * N)[0..N]);
            const nxt_masks = tails.packBatchMasks(T, predicate(D, nv0).lanes, predicate(D, nv1).lanes, predicate(D, nv2).lanes, predicate(D, nv3).lanes);
            const nxt_cnt: usize = @popCount(nxt_masks);

            if (nxt_cnt >= overhang) {
                tails.storeBatchUnmasked(T, dst_cur, cur_v0, cur_v1, cur_v2, cur_v3, cur_masks);
                dst_cur += cur_cnt;
            } else if (cur_cnt != 0) {
                @branchHint(.unlikely);
                tails.storeBatchExactCold(T, dst_cur, cur_v0, cur_v1, cur_v2, cur_v3, cur_masks, cur_cnt);
                dst_cur += cur_cnt;
            }

            cur_v0 = nv0;
            cur_v1 = nv1;
            cur_v2 = nv2;
            cur_v3 = nv3;
            cur_masks = nxt_masks;
            cur_cnt = nxt_cnt;
            src_cur = nxt_ptr;
        }
    }

    const rem_cap = (@intFromPtr(dst_end) - @intFromPtr(dst_cur)) / @sizeOf(T);
    if (cur_cnt <= rem_cap) {
        if (cur_cnt != 0) {
            tails.storeBatchExactCold(T, dst_cur, cur_v0, cur_v1, cur_v2, cur_v3, cur_masks, cur_cnt);
            dst_cur += cur_cnt;
        }
        src_cur += width;
    }

    const c = (@intFromPtr(src_cur) - @intFromPtr(src.ptr)) / @sizeOf(T);
    const w = (@intFromPtr(dst_cur) - @intFromPtr(dst.ptr)) / @sizeOf(T);
    return tails.finishSingleBlocksCold(T, src, dst, c, w, predicate);
}

// Low-selectivity bulk engine: branchless unmasked stores into a 4K-alias-guarded L1D
// staging buffer, flushed with exact copyExactStage.
noinline fn filterBulkSparse(comptime T: type, src: []const T, dst: []T, consumed_in: usize, written_in: usize, comptime predicate: anytype) PackedFilterResult {
    const N = 16 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const width = 4 * N;
    const overhang = tails.storeOverhang(T);
    const stage_flush = 256 / @sizeOf(T);
    const stage_cap = stage_flush + width + overhang;
    const alias_shift = 1024 / @sizeOf(T);

    var stage_raw: [stage_cap + alias_shift]T align(16) = undefined;
    const ctrl0_addr: usize = switch (@sizeOf(T)) {
        1 => @intFromPtr(&compact_bytes.permutations[0]),
        2 => @intFromPtr(&compact_word.compress8_controls[0]),
        4 => @intFromPtr(&compact_wide.dword4_shuf[0]),
        8 => @intFromPtr(&compact_wide.qword2_compress_controls[0]),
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
            tails.copyExactStage(T, dst.ptr + written, stage, buf_len);
            written += buf_len;
            buf_len = 0;
        }
        if (dst.len - written < buf_len + width) {
            @branchHint(.unlikely);
            if (buf_len != 0) {
                tails.copyExactStage(T, dst.ptr + written, stage, buf_len);
                written += buf_len;
                buf_len = 0;
            }
            break;
        }
        const v0 = D.load(src[consumed..]);
        const v1 = D.load(src[consumed + N ..]);
        const v2 = D.load(src[consumed + 2 * N ..]);
        const v3 = D.load(src[consumed + 3 * N ..]);
        const masks = tails.packBatchMasks(T, predicate(D, v0).lanes, predicate(D, v1).lanes, predicate(D, v2).lanes, predicate(D, v3).lanes);
        tails.storeBatchUnmasked(T, stage + buf_len, v0, v1, v2, v3, masks);
        buf_len += @popCount(masks);
        consumed += width;
    }

    if (buf_len != 0) {
        tails.copyExactStage(T, dst.ptr + written, stage, buf_len);
        written += buf_len;
    }
    return tails.finishSingleBlocksCold(T, src, dst, consumed, written, predicate);
}

inline fn callBulkEngine(comptime T: type, src: []const T, dst: []T, consumed: usize, written: usize, batch_cnt: usize, comptime predicate: anytype) PackedFilterResult {
    if (batch_cnt < tails.storeOverhang(T)) return filterBulkSparse(T, src, dst, consumed, written, predicate);
    return filterBulkDense(T, src, dst, consumed, written, predicate);
}

pub inline fn filter(comptime T: type, src: []const T, dst: []T, comptime predicate: anytype) PackedFilterResult {
    const N = 16 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const width = 4 * N;
    const all_bytes = tails.allBytes16(T);

    if (dst.len == 0) {
        @branchHint(.unlikely);
        if (src.len >= N) {
            const b0 = tails.maskBits16(T, predicate(D, D.load(src)).lanes);
            if (b0 != 0) return .{ .consumed = tails.ctzNonZero(b0), .written = 0 };
            if (src.len == N) return .{ .consumed = N, .written = 0 };
            return tails.findFirstAtCapCold(T, src, N, 0, predicate);
        }
        return tails.filterTailCold(T, src, dst, 0, 0, predicate);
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
                if (comptime @import("builtin").cpu.arch == .aarch64 and @sizeOf(T) == 1) {
                    const masks = tails.packBatchMasks(T, m0, m1, m2, m3);
                    if (masks != ~@as(u64, 0)) {
                        written = consumed;
                        if (masks == 0) {
                            consumed = skipDroppedBatches(T, src, consumed + width, predicate);
                            if (consumed == src.len) return .{ .consumed = consumed, .written = written };
                            if (src.len - consumed >= 3 * width and dst.len - written >= 2 * width) {
                                const d0 = D.load(src[consumed..]);
                                const d1 = D.load(src[consumed + N ..]);
                                const d2 = D.load(src[consumed + 2 * N ..]);
                                const d3 = D.load(src[consumed + 3 * N ..]);
                                const dm = tails.packBatchMasks(T, predicate(D, d0).lanes, predicate(D, d1).lanes, predicate(D, d2).lanes, predicate(D, d3).lanes);
                                const added: usize = @popCount(dm);
                                tails.storeBatchExactCold(T, dst.ptr + written, d0, d1, d2, d3, dm, added);
                                return callBulkEngine(T, src, dst, consumed + width, written + added, added, predicate);
                            }
                            break;
                        }
                        const added: usize = @popCount(masks);
                        tails.storeBatchExactInline(T, dst.ptr + written, v0, v1, v2, v3, masks, added);
                        consumed += width;
                        written += added;
                        if (src.len - consumed >= 2 * width and dst.len - written >= 2 * width) {
                            return callBulkEngine(T, src, dst, consumed, written, added, predicate);
                        }
                        if (consumed == src.len) return .{ .consumed = consumed, .written = written };
                        break;
                    }
                    D.store(dst[consumed..], v0);
                    D.store(dst[consumed + N ..], v1);
                    D.store(dst[consumed + 2 * N ..], v2);
                    D.store(dst[consumed + 3 * N ..], v3);
                    continue;
                }
                if (tails.maskBytes16(T, (m0 & m1) & (m2 & m3)) != all_bytes) {
                    written = consumed;
                    if (tails.maskBytes16(T, (m0 | m1) | (m2 | m3)) == 0) {
                        consumed = skipDroppedBatches(T, src, consumed + width, predicate);
                        if (consumed == src.len) return .{ .consumed = consumed, .written = written };
                        if (src.len - consumed >= 3 * width and dst.len - written >= 2 * width) {
                            const d0 = D.load(src[consumed..]);
                            const d1 = D.load(src[consumed + N ..]);
                            const d2 = D.load(src[consumed + 2 * N ..]);
                            const d3 = D.load(src[consumed + 3 * N ..]);
                            const dm = tails.packBatchMasks(T, predicate(D, d0).lanes, predicate(D, d1).lanes, predicate(D, d2).lanes, predicate(D, d3).lanes);
                            const added: usize = @popCount(dm);
                            tails.storeBatchExactCold(T, dst.ptr + written, d0, d1, d2, d3, dm, added);
                            return callBulkEngine(T, src, dst, consumed + width, written + added, added, predicate);
                        }
                        break;
                    }
                    const masks = tails.packBatchMasks(T, m0, m1, m2, m3);
                    const added: usize = @popCount(masks);
                    tails.storeBatchExactCold(T, dst.ptr + written, v0, v1, v2, v3, masks, added);
                    consumed += width;
                    written += added;
                    if (src.len - consumed >= 2 * width and dst.len - written >= 2 * width) {
                        return callBulkEngine(T, src, dst, consumed, written, added, predicate);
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
                if (consumed == src.len) return .{ .consumed = consumed, .written = written };
                if (written == dst.len) return tails.findFirstAtCapCold(T, src, consumed, written, predicate);
            }
        } else {
            const b0 = tails.maskBits16(T, predicate(D, D.load(src)).lanes);
            if (b0 == 0) consumed = skipDroppedBatches(T, src, N, predicate);
            if (consumed == src.len) return .{ .consumed = consumed, .written = written };
        }
    }

    return tails.finishSingleBlocksCold(T, src, dst, consumed, written, predicate);
}
