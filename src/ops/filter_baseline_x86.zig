//! Pure SSE2 (x86-64 baseline) vectorized resumable filtering (`filterInto`)
//! across all 10 element types (`u8..f64`), without SSSE3, POPCNT, or BMI.
const std = @import("std");
const blocks = @import("../block.zig");
const base = @import("compact_baseline_x86.zig");

const Bytes16 = base.Bytes16;
const Qwords2 = base.Qwords2;

pub const PackedFilterResult = packed struct { consumed: usize, written: usize };

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    return base.supportedType(T) and lanes == 16 / @sizeOf(T);
}

fn BatchMask(comptime T: type) type {
    return if (@sizeOf(T) == 1) u64 else u32;
}

inline fn maskBits16(comptime T: type, selected: @Vector(16 / @sizeOf(T), bool)) u32 {
    return switch (@sizeOf(T)) {
        1 => base.scalarBits(u32, base.pmovmskb128(@select(u8, selected, @as(Bytes16, @splat(0xff)), @as(Bytes16, @splat(0))))),
        2 => blk: {
            const raw = @select(i16, selected, @as(@Vector(8, i16), @splat(-1)), @as(@Vector(8, i16), @splat(0)));
            break :blk base.scalarBits(u32, base.pmovmskb128(@bitCast(base.packsswb128(raw, @splat(0)))));
        },
        4 => base.scalarBits(u32, base.movmskps128(@bitCast(@select(u32, selected, @as(@Vector(4, u32), @splat(~@as(u32, 0))), @as(@Vector(4, u32), @splat(0)))))),
        8 => base.scalarBits(u32, base.movmskpd128(@bitCast(@select(u64, selected, @as(Qwords2, @splat(~@as(u64, 0))), @as(Qwords2, @splat(0)))))),
        else => unreachable,
    };
}

inline fn maskBytes16(comptime T: type, selected: @Vector(16 / @sizeOf(T), bool)) u32 {
    if (comptime @sizeOf(T) == 2) {
        const raw = @select(u16, selected, @as(@Vector(8, u16), @splat(0xffff)), @as(@Vector(8, u16), @splat(0)));
        return base.scalarBits(u32, base.pmovmskb128(@bitCast(raw)));
    }
    return maskBits16(T, selected);
}

inline fn allBytes16(comptime T: type) comptime_int {
    return switch (@sizeOf(T)) { 1, 2 => 0xffff, 4 => 0xf, 8 => 0x3, else => unreachable };
}

inline fn countMask16(comptime T: type, bits: u32) usize {
    return switch (@sizeOf(T)) {
        1 => base.pop16(@truncate(bits)),
        2 => base.pop8(@truncate(bits)),
        4 => base.pop4(@truncate(bits)),
        8 => base.pop2(@truncate(bits)),
        else => unreachable,
    };
}

inline fn countBatchMask(comptime T: type, masks: BatchMask(T)) usize {
    return switch (@sizeOf(T)) { 1, 2 => @popCount(masks), 4 => base.pop16(@truncate(masks)), 8 => base.pop8(@truncate(masks)), else => unreachable };
}

inline fn evalBatchMasks(comptime T: type, src_ptr: [*]const T, comptime predicate: anytype) BatchMask(T) {
    const N = 16 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    if (comptime @sizeOf(T) == 2) {
        const s0 = @select(i16, predicate(D, D.load(src_ptr[0..N])).lanes, @as(@Vector(8, i16), @splat(-1)), @as(@Vector(8, i16), @splat(0)));
        const s1 = @select(i16, predicate(D, D.load((src_ptr + N)[0..N])).lanes, @as(@Vector(8, i16), @splat(-1)), @as(@Vector(8, i16), @splat(0)));
        const s2 = @select(i16, predicate(D, D.load((src_ptr + 2 * N)[0..N])).lanes, @as(@Vector(8, i16), @splat(-1)), @as(@Vector(8, i16), @splat(0)));
        const s3 = @select(i16, predicate(D, D.load((src_ptr + 3 * N)[0..N])).lanes, @as(@Vector(8, i16), @splat(-1)), @as(@Vector(8, i16), @splat(0)));
        const p01: u32 = base.scalarBits(u32, base.pmovmskb128(@bitCast(base.packsswb128(s0, s1))));
        const p23: u32 = base.scalarBits(u32, base.pmovmskb128(@bitCast(base.packsswb128(s2, s3))));
        return p01 | (p23 << 16);
    }
    const M = BatchMask(T);
    const b0: M = maskBits16(T, predicate(D, D.load(src_ptr[0..N])).lanes);
    const b1: M = maskBits16(T, predicate(D, D.load((src_ptr + N)[0..N])).lanes);
    const b2: M = maskBits16(T, predicate(D, D.load((src_ptr + 2 * N)[0..N])).lanes);
    const b3: M = maskBits16(T, predicate(D, D.load((src_ptr + 3 * N)[0..N])).lanes);
    return b0 | (b1 << N) | (b2 << (2 * N)) | (b3 << (3 * N));
}

inline fn storeBatchUnmaskedFromSrc(comptime T: type, out_ptr: [*]T, src_ptr: [*]const T, packed_masks: BatchMask(T)) void {
    if (comptime @sizeOf(T) == 8) {
        var pos: usize = 0;
        base.qword.compress8Branchless(T, src_ptr, out_ptr, &pos, @truncate(packed_masks));
        return;
    }
    const N = 16 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const mask_unit: BatchMask(T) = (1 << N) - 1;
    var pos: usize = 0;
    inline for (0..4) |k| {
        pos += base.storeVecUnmasked(T, out_ptr + pos, D.load((src_ptr + k * N)[0..N]), @truncate((packed_masks >> (k * N)) & mask_unit));
    }
}

inline fn scatterBatchScalar(comptime T: type, dst_ptr: [*]T, src_ptr: [*]const T, packed_masks: BatchMask(T)) usize {
    var pos: usize = 0;
    var m = packed_masks;
    while (m != 0) {
        const lane = if (BatchMask(T) == u64) base.ctzNonZero64(m) else base.ctzNonZero32(m);
        dst_ptr[pos] = src_ptr[lane];
        pos += 1;
        m &= m - 1;
    }
    return pos;
}

noinline fn storeBatchExactCold(comptime T: type, dst_ptr: [*]T, src_ptr: [*]const T, packed_masks: BatchMask(T), total_count: usize) void {
    if (total_count == 0) return;
    if (comptime @sizeOf(T) == 8) {
        _ = scatterBatchScalar(T, dst_ptr, src_ptr, packed_masks);
        return;
    }
    const width = 4 * (16 / @sizeOf(T));
    var tmp: [width + base.storeOverhang(T)]T align(16) = undefined;
    storeBatchUnmaskedFromSrc(T, &tmp, src_ptr, packed_masks);
    base.copyExactUpTo64(T, dst_ptr, &tmp, total_count);
}

noinline fn finishPartialBlock(comptime T: type, dst: []T, consumed: usize, written_in: usize, bits_in: u32, values: @Vector(16 / @sizeOf(T), T)) PackedFilterResult {
    const N = 16 / @sizeOf(T);
    var written = written_in;
    var b = bits_in;
    const scalars: [N]T = values;
    while (b != 0) {
        const lane = base.ctzNonZero32(b);
        if (written == dst.len) return .{ .consumed = consumed + lane, .written = written };
        dst[written] = scalars[lane];
        written += 1;
        b &= b - 1;
    }
    unreachable;
}

inline fn loadPair16(comptime T: type, comptime elems: usize, first: *const [elems]T, second: *const [elems]T) @Vector(16 / @sizeOf(T), T) {
    const byte_w = elems * @sizeOf(T);
    const Word = @Int(.unsigned, 8 * byte_w);
    const words: @Vector(2, Word) = .{ @bitCast(first.*), @bitCast(second.*) };
    return @bitCast(std.simd.repeat(16 / byte_w, words));
}

inline fn filterShortPair(comptime T: type, comptime width: usize, src: []const T, dst: []T, consumed: usize, written_in: usize, comptime predicate: anytype) PackedFilterResult {
    const N = 16 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const tail_src = src[consumed..];
    const rem = tail_src.len;
    const values = loadPair16(T, width, tail_src[0..width], tail_src[rem - width ..][0..width]);
    const head_mask: u32 = (@as(u32, 1) << width) - 1;
    const tail_mask: u32 = head_mask << width;
    const full_mask: u32 = head_mask | tail_mask;
    const selected = maskBits16(T, predicate(D, values).lanes) & full_mask;
    if (selected == 0) return .{ .consumed = src.len, .written = written_in };
    if (selected == full_mask) {
        const n = @min(rem, dst.len - written_in);
        base.copyExactUpTo64(T, dst.ptr + written_in, tail_src.ptr, n);
        return .{ .consumed = consumed + n, .written = written_in + n };
    }
    const overlap: u5 = @intCast(2 * width - rem);
    if (comptime width >= 4) {
        const physical: u32 = selected & (head_mask | ((tail_mask << overlap) & full_mask));
        const count = countMask16(T, physical);
        if (dst.len - written_in >= count) {
            _ = base.storeVecExact(T, dst.ptr + written_in, values, physical);
            return .{ .consumed = src.len, .written = written_in + count };
        }
    }
    var kept: u32 = (selected & head_mask) | ((selected >> overlap) & tail_mask);
    var written = written_in;
    while (kept != 0) {
        const idx = base.ctzNonZero32(kept);
        if (written == dst.len) return .{ .consumed = consumed + idx, .written = written };
        dst[written] = tail_src[idx];
        written += 1;
        kept &= kept - 1;
    }
    return .{ .consumed = src.len, .written = written };
}

inline fn filterTail(comptime T: type, src: []const T, dst: []T, consumed: usize, written: usize, comptime predicate: anytype) PackedFilterResult {
    const rem = src.len - consumed;
    if (rem == 0) return .{ .consumed = consumed, .written = written };
    if (rem == 1) {
        const S = blocks.Block(T, .{ .fixed = 1 });
        if (predicate(S, S.splat(src[consumed])).lanes[0]) {
            if (written < dst.len) {
                dst[written] = src[consumed];
                return .{ .consumed = consumed + 1, .written = written + 1 };
            }
            return .{ .consumed = consumed, .written = written };
        }
        return .{ .consumed = consumed + 1, .written = written };
    }
    if (comptime @sizeOf(T) == 1) {
        if (rem >= 8) return filterShortPair(T, 8, src, dst, consumed, written, predicate);
        if (rem >= 4) return filterShortPair(T, 4, src, dst, consumed, written, predicate);
        return filterShortPair(T, 2, src, dst, consumed, written, predicate);
    }
    if (comptime @sizeOf(T) == 2) {
        if (rem >= 4) return filterShortPair(T, 4, src, dst, consumed, written, predicate);
        return filterShortPair(T, 2, src, dst, consumed, written, predicate);
    }
    if (comptime @sizeOf(T) == 4) return filterShortPair(T, 2, src, dst, consumed, written, predicate);
    unreachable;
}

noinline fn filterTailCold(comptime T: type, src: []const T, dst: []T, consumed: usize, written: usize, comptime predicate: anytype) PackedFilterResult {
    return filterTail(T, src, dst, consumed, written, predicate);
}

noinline fn findFirstAtCapCold(comptime T: type, src: []const T, start: usize, written: usize, comptime predicate: anytype) PackedFilterResult {
    const N = 16 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const width = 4 * N;
    var offset = start;
    while (src.len - offset >= width) : (offset += width) {
        const b0 = maskBits16(T, predicate(D, D.load(src[offset..])).lanes);
        const b1 = maskBits16(T, predicate(D, D.load(src[offset + N ..])).lanes);
        const b2 = maskBits16(T, predicate(D, D.load(src[offset + 2 * N ..])).lanes);
        const b3 = maskBits16(T, predicate(D, D.load(src[offset + 3 * N ..])).lanes);
        if ((b0 | b1 | b2 | b3) != 0) {
            if (b0 != 0) return .{ .consumed = offset + base.ctzNonZero32(b0), .written = written };
            if (b1 != 0) return .{ .consumed = offset + N + base.ctzNonZero32(b1), .written = written };
            if (b2 != 0) return .{ .consumed = offset + 2 * N + base.ctzNonZero32(b2), .written = written };
            return .{ .consumed = offset + 3 * N + base.ctzNonZero32(b3), .written = written };
        }
    }
    while (src.len - offset >= N) : (offset += N) {
        const b = maskBits16(T, predicate(D, D.load(src[offset..])).lanes);
        if (b != 0) return .{ .consumed = offset + base.ctzNonZero32(b), .written = written };
    }
    const S = blocks.Block(T, .{ .fixed = 1 });
    while (offset < src.len) : (offset += 1) {
        if (predicate(S, S.splat(src[offset])).lanes[0]) return .{ .consumed = offset, .written = written };
    }
    return .{ .consumed = src.len, .written = written };
}

inline fn skipDroppedBatches(comptime T: type, src: []const T, start: usize, comptime predicate: anytype) usize {
    const N = 16 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const width = 4 * N;
    var offset = start;
    while (src.len - offset >= width) : (offset += width) {
        if (comptime @sizeOf(T) == 8) {
            if (evalBatchMasks(T, src.ptr + offset, predicate) != 0) return offset;
        } else {
            const m0 = predicate(D, D.load(src[offset..])).lanes;
            const m1 = predicate(D, D.load(src[offset + N ..])).lanes;
            const m2 = predicate(D, D.load(src[offset + 2 * N ..])).lanes;
            const m3 = predicate(D, D.load(src[offset + 3 * N ..])).lanes;
            if (maskBytes16(T, (m0 | m1) | (m2 | m3)) != 0) return offset;
        }
    }
    return offset;
}

noinline fn finishSingleBlocksCold(comptime T: type, src: []const T, dst: []T, consumed_in: usize, written_in: usize, comptime predicate: anytype) PackedFilterResult {
    const N = 16 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const all_bits = (1 << N) - 1;
    var consumed = consumed_in;
    var written = written_in;

    while (src.len - consumed >= N) : (consumed += N) {
        const values = D.load(src[consumed..]);
        const bits = maskBits16(T, predicate(D, values).lanes);
        if (bits == 0) continue;
        if (bits == all_bits) {
            if (dst.len - written < N) {
                @branchHint(.unlikely);
                const n = dst.len - written;
                base.copyExactUpTo64(T, dst.ptr + written, src.ptr + consumed, n);
                return .{ .consumed = consumed + n, .written = dst.len };
            }
            D.store(dst[written..], values);
            written += N;
        } else if (comptime @sizeOf(T) == 8) {
            if (written == dst.len) return .{ .consumed = consumed + (bits >> 1), .written = written };
            dst[written] = src[consumed + (bits >> 1)];
            written += 1;
        } else {
            const count = countMask16(T, bits);
            if (dst.len - written < count) {
                @branchHint(.unlikely);
                return finishPartialBlock(T, dst, consumed, written, bits, values);
            }
            _ = base.storeVecExact(T, dst.ptr + written, values, bits);
            written += count;
        }
    }
    return filterTail(T, src, dst, consumed, written, predicate);
}

noinline fn filterBulkDense(comptime T: type, src: []const T, dst: []T, consumed_in: usize, written_in: usize, comptime predicate: anytype) PackedFilterResult {
    const width = 4 * (16 / @sizeOf(T));
    const overhang = base.storeOverhang(T);
    var src_cur = src.ptr + consumed_in;
    const src_limit = src.ptr + (src.len - 2 * width);
    var dst_cur = dst.ptr + written_in;
    const dst_end = dst.ptr + dst.len;
    const dst_safe = if (dst.len >= 2 * width) dst_end - 2 * width else dst.ptr;
    var cur_masks = evalBatchMasks(T, src_cur, predicate);
    var cur_cnt = countBatchMask(T, cur_masks);

    if (dst.len >= 2 * width) {
        while (@intFromPtr(src_cur) <= @intFromPtr(src_limit) and @intFromPtr(dst_cur) <= @intFromPtr(dst_safe)) {
            const nxt_ptr = src_cur + width;
            const nxt_masks = evalBatchMasks(T, nxt_ptr, predicate);
            const nxt_cnt = countBatchMask(T, nxt_masks);
            if (nxt_cnt >= overhang) {
                storeBatchUnmaskedFromSrc(T, dst_cur, src_cur, cur_masks);
                dst_cur += cur_cnt;
            } else if (cur_cnt != 0) {
                @branchHint(.unlikely);
                storeBatchExactCold(T, dst_cur, src_cur, cur_masks, cur_cnt);
                dst_cur += cur_cnt;
            }
            cur_masks = nxt_masks;
            cur_cnt = nxt_cnt;
            src_cur = nxt_ptr;
        }
    }
    const rem_cap = (@intFromPtr(dst_end) - @intFromPtr(dst_cur)) / @sizeOf(T);
    if (cur_cnt <= rem_cap) {
        if (cur_cnt != 0) {
            storeBatchExactCold(T, dst_cur, src_cur, cur_masks, cur_cnt);
            dst_cur += cur_cnt;
        }
        src_cur += width;
    }
    return finishSingleBlocksCold(T, src, dst, (@intFromPtr(src_cur) - @intFromPtr(src.ptr)) / @sizeOf(T), (@intFromPtr(dst_cur) - @intFromPtr(dst.ptr)) / @sizeOf(T), predicate);
}

noinline fn filterBulkSparse(comptime T: type, src: []const T, dst: []T, consumed_in: usize, written_in: usize, comptime predicate: anytype) PackedFilterResult {
    const N = 16 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const width = 4 * N;
    const dense_thresh = switch (@sizeOf(T)) { 1 => 12, 2 => 8, 4 => 5, 8 => 3, else => unreachable };
    var consumed = consumed_in;
    var written = written_in;
    while (src.len - consumed >= width and dst.len - written >= width) {
        const masks = if (comptime @sizeOf(T) == 8) blk: {
            const m = evalBatchMasks(T, src.ptr + consumed, predicate);
            if (m == 0) { consumed += width; continue; }
            break :blk m;
        } else blk: {
            const m0 = predicate(D, D.load(src[consumed..])).lanes;
            const m1 = predicate(D, D.load(src[consumed + N ..])).lanes;
            const m2 = predicate(D, D.load(src[consumed + 2 * N ..])).lanes;
            const m3 = predicate(D, D.load(src[consumed + 3 * N ..])).lanes;
            if (maskBytes16(T, (m0 | m1) | (m2 | m3)) == 0) { consumed += width; continue; }
            break :blk evalBatchMasks(T, src.ptr + consumed, predicate);
        };
        const cnt = countBatchMask(T, masks);
        if (cnt > dense_thresh and src.len - consumed >= 3 * width and dst.len - written >= 2 * width) {
            @branchHint(.unlikely);
            storeBatchExactCold(T, dst.ptr + written, src.ptr + consumed, masks, cnt);
            return filterBulkDense(T, src, dst, consumed + width, written + cnt, predicate);
        }
        written += scatterBatchScalar(T, dst.ptr + written, src.ptr + consumed, masks);
        consumed += width;
    }
    return finishSingleBlocksCold(T, src, dst, consumed, written, predicate);
}

inline fn dispatchMixed(comptime T: type, src: []const T, dst: []T, consumed: usize, written: usize, masks: BatchMask(T), comptime predicate: anytype) PackedFilterResult {
    const width = 4 * (16 / @sizeOf(T));
    const sparse_cut = switch (@sizeOf(T)) { 1 => 10, 2 => 6, 4 => 4, 8 => 2, else => unreachable };
    const added = countBatchMask(T, masks);
    storeBatchExactCold(T, dst.ptr + written, src.ptr + consumed, masks, added);
    const next_c = consumed + width;
    const next_w = written + added;
    if (src.len - next_c >= 2 * width and dst.len - next_w >= 2 * width) {
        if (added <= sparse_cut) return filterBulkSparse(T, src, dst, next_c, next_w, predicate);
        return filterBulkDense(T, src, dst, next_c, next_w, predicate);
    }
    if (next_c == src.len) return .{ .consumed = next_c, .written = next_w };
    return finishSingleBlocksCold(T, src, dst, next_c, next_w, predicate);
}

pub inline fn filter(comptime T: type, src: []const T, dst: []T, comptime predicate: anytype) PackedFilterResult {
    const N = 16 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const width = 4 * N;
    const all_bytes = allBytes16(T);

    if (dst.len == 0) {
        @branchHint(.unlikely);
        if (src.len >= N) {
            const b0 = maskBits16(T, predicate(D, D.load(src)).lanes);
            if (b0 != 0) return .{ .consumed = base.ctzNonZero32(b0), .written = 0 };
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
                const is_all = if (comptime @sizeOf(T) == 8)
                    evalBatchMasks(T, src.ptr + consumed, predicate) == 0xff
                else blk: {
                    const m0 = predicate(D, D.load(src[consumed..])).lanes;
                    const m1 = predicate(D, D.load(src[consumed + N ..])).lanes;
                    const m2 = predicate(D, D.load(src[consumed + 2 * N ..])).lanes;
                    const m3 = predicate(D, D.load(src[consumed + 3 * N ..])).lanes;
                    break :blk maskBytes16(T, (m0 & m1) & (m2 & m3)) == all_bytes;
                };
                if (!is_all) {
                    written = consumed;
                    const masks = evalBatchMasks(T, src.ptr + consumed, predicate);
                    if (masks == 0) {
                        consumed = skipDroppedBatches(T, src, consumed + width, predicate);
                        if (consumed == src.len) return .{ .consumed = consumed, .written = written };
                        if (src.len - consumed >= 3 * width and dst.len - written >= 2 * width)
                            return dispatchMixed(T, src, dst, consumed, written, evalBatchMasks(T, src.ptr + consumed, predicate), predicate);
                        break;
                    }
                    return dispatchMixed(T, src, dst, consumed, written, masks, predicate);
                }
                inline for (0..4) |k| D.store(dst[consumed + k * N ..], D.load(src[consumed + k * N ..]));
            } else {
                written = consumed;
                if (consumed == src.len) return .{ .consumed = consumed, .written = written };
                if (written == dst.len) return findFirstAtCapCold(T, src, consumed, written, predicate);
            }
        } else {
            const b0 = maskBits16(T, predicate(D, D.load(src)).lanes);
            if (b0 == 0) consumed = skipDroppedBatches(T, src, N, predicate);
            if (consumed == src.len) return .{ .consumed = consumed, .written = written };
        }
    }
    return finishSingleBlocksCold(T, src, dst, consumed, written, predicate);
}
