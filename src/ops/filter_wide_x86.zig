//! Public x86-64 AVX2 wide filterInto façade (16/32/64-bit elements).
const std = @import("std");
const builtin = @import("builtin");
const blocks = @import("../block.zig");
const find_x86 = @import("find_x86.zig");
const prim = @import("filter_wide_prim_x86.zig");
const tails = @import("filter_wide_tails_x86.zig");
const bulk = @import("filter_wide_bulk_x86.zig");

pub const PackedFilterResult = prim.PackedFilterResult;

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    const is_wide = T == u16 or T == i16 or T == u32 or T == i32 or T == f32 or T == u64 or T == i64 or T == f64;
    return is_wide and lanes == 32 / @sizeOf(T) and
        builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
        std.Target.x86.featureSetHasAll(builtin.cpu.features, &.{ .avx2, .popcnt });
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
        if (prim.maskBytesFull(T, (m0 | m1) | (m2 | m3)) != 0) break;
    }
    return offset;
}

// Single-fallthrough entry: one finishSingleBlocks/filterTail copy, zero batch-0 reload,
// and tail-calls into noinline bulk engines for long mixed runs.
pub inline fn filter(comptime T: type, src: []const T, dst: []T, comptime predicate: anytype) PackedFilterResult {
    const N = 32 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const width = 4 * N;
    const all_bytes = prim.allBytesFull(T);

    if (dst.len == 0) {
        @branchHint(.unlikely);
        if (src.len >= N) {
            const b0 = prim.maskBitsFull(T, predicate(D, D.load(src)).lanes);
            if (b0 != 0) return .{ .consumed = prim.ctzNonZero(b0), .written = 0 };
            if (src.len == N) return .{ .consumed = N, .written = 0 };
            return findFirstAtCapCold(T, src, N, 0, predicate);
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
                if (prim.maskBytesFull(T, (m0 & m1) & (m2 & m3)) != all_bytes) {
                    written = consumed;
                    if (prim.maskBytesFull(T, (m0 | m1) | (m2 | m3)) == 0) {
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
            const b0 = prim.maskBitsFull(T, predicate(D, D.load(src)).lanes);
            if (b0 == 0) consumed = skipDroppedBatches(T, src, N, predicate);
        }
    }

    return tails.finishSingleBlocks(T, src, dst, consumed, written, predicate);
}
