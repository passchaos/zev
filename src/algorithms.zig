const std = @import("std");
const blocks = @import("block.zig");
const memory = @import("memory.zig");

/// Callbacks are comptime, lane-independent functions over a descriptor and vectors.
/// Output may exactly alias an input. Partial output/input overlap is a precondition violation.
pub fn map(comptime T: type, src: []const T, dst: []T, comptime transform: anytype) error{LengthMismatch}!void {
    if (src.len != dst.len) return error.LengthMismatch;
    memory.assertTransformAlias(T, src, dst);
    const D = blocks.Block(T, .native);
    const S = blocks.Block(T, .{ .fixed = 1 });
    var chunks = D.chunks(src.len);
    while (chunks.full()) |chunk| chunk.store(dst, transform(D, chunk.load(src)));
    if (chunks.tail()) |tail| {
        for (tail.offset..src.len) |i| dst[i] = transform(S, S.splat(src[i]))[0];
    }
}

pub fn zip(comptime T: type, a: []const T, b: []const T, dst: []T, comptime transform: anytype) error{LengthMismatch}!void {
    if (a.len != b.len or a.len != dst.len) return error.LengthMismatch;
    memory.assertTransformAlias(T, a, dst);
    memory.assertTransformAlias(T, b, dst);
    const D = blocks.Block(T, .native);
    const S = blocks.Block(T, .{ .fixed = 1 });
    var chunks = D.chunks(a.len);
    while (chunks.full()) |chunk| chunk.store(dst, transform(D, chunk.load(a), chunk.load(b)));
    if (chunks.tail()) |tail| {
        for (tail.offset..a.len) |i| dst[i] = transform(S, S.splat(a[i]), S.splat(b[i]))[0];
    }
}

pub fn countIf(comptime T: type, src: []const T, comptime predicate: anytype) usize {
    const D = blocks.Block(T, .native);
    const x86 = @import("ops/count_x86.zig");
    if (!@inComptime() and comptime x86.supported(T, D.N)) return x86.count(T, src, predicate);
    const S = blocks.Block(T, .{ .fixed = 1 });
    var result: usize = 0;
    var chunks = D.chunks(src.len);
    while (chunks.full()) |chunk| result += predicate(D, chunk.load(src)).count();
    if (chunks.tail()) |tail| {
        for (src[tail.offset..]) |value| result += predicate(S, S.splat(value)).count();
    }
    return result;
}

pub fn findFirst(comptime T: type, src: []const T, comptime predicate: anytype) ?usize {
    const D = blocks.Block(T, .native);
    const S = blocks.Block(T, .{ .fixed = 1 });
    var chunks = D.chunks(src.len);
    while (chunks.full()) |chunk| {
        if (predicate(D, chunk.load(src)).first()) |lane| return chunk.offset + lane;
    }
    if (chunks.tail()) |tail| {
        for (tail.offset..src.len) |i| if (predicate(S, S.splat(src[i])).any()) return i;
    }
    return null;
}

pub const FilterResult = struct { consumed: usize, written: usize };

inline fn filterBatchPrefixX86(comptime T: type, src: []const T, dst: []T, comptime predicate: anytype) FilterResult {
    const D = blocks.Block(T, .{ .fixed = 32 });
    const width = 4 * D.N;
    const limit = @min(src.len, dst.len);
    var offset: usize = 0;
    while (limit - offset >= width) : (offset += width) {
        var values: [4]D.V = undefined;
        var masks: [4]D.Mask = undefined;
        var all_kept = D.Mask.splat(true);
        inline for (&values, &masks, 0..) |*value, *mask, block| {
            value.* = D.load(src[offset + block * D.N ..]);
            mask.* = predicate(D, value.*);
            all_kept = all_kept.andWith(mask.*);
        }
        if (!all_kept.all()) {
            inline for (masks, 0..) |mask, block| {
                if (mask.any()) return .{ .consumed = offset + block * D.N, .written = offset };
            }
            // Skip the empty batch already examined, then resume at a nonempty block.
            const start = offset + width;
            const end = src.len - src.len % width;
            const first = firstKeptInBatches(T, src, start, predicate, false) orelse end;
            return .{ .consumed = first, .written = offset };
        }
        inline for (values, 0..) |value, block| D.store(dst[offset + block * D.N ..], value);
    }
    return .{ .consumed = offset, .written = offset };
}

// Start at a batch boundary. When output has room, return the matching block's start.
inline fn firstKeptInBatches(comptime T: type, src: []const T, start: usize, comptime predicate: anytype, comptime exact_lane: bool) ?usize {
    const D = blocks.Block(T, .{ .fixed = 32 });
    const width = 4 * D.N;
    var offset = start;
    while (src.len - offset >= width) : (offset += width) {
        var masks: [4]D.Mask = undefined;
        var kept = D.Mask.splat(false);
        inline for (&masks, 0..) |*mask, block| {
            mask.* = predicate(D, D.load(src[offset + block * D.N ..]));
            kept = kept.orWith(mask.*);
        }
        if (kept.any()) {
            inline for (masks, 0..) |mask, block| {
                if (exact_lane) {
                    if (mask.first()) |lane| return offset + block * D.N + lane;
                } else if (mask.any()) {
                    return offset + block * D.N;
                }
            }
            unreachable;
        }
    }
    return null;
}

inline fn filterBytesX86(comptime T: type, comptime lanes: usize, src: []const T, dst: []T, comptime predicate: anytype) FilterResult {
    if (src.len < 8) return filterTinyBytesX86(T, src, dst, predicate);
    if (lanes == 32 and src.len >= 128) {
        @branchHint(.unlikely);
        return filterLongBytesX86(T, src, dst, predicate);
    }
    return filterBlocksX86(T, lanes, src, dst, .{ .consumed = 0, .written = 0 }, predicate, false);
}

// LLVM lowers the packed pair as an integer across the long-path call.
const LongFilterResult = packed struct { consumed: usize, written: usize };

inline fn filterLongBytesX86(comptime T: type, src: []const T, dst: []T, comptime predicate: anytype) FilterResult {
    std.debug.assert(src.len >= 128);
    var prefix: FilterResult = .{ .consumed = 0, .written = 0 };
    if (dst.len == 0) {
        const full = src.len - src.len % 128;
        if (firstKeptInBatches(T, src, 0, predicate, true)) |first| return .{ .consumed = first, .written = 0 };
        prefix.consumed = full;
    } else if (dst.len >= 128) {
        prefix = filterBatchPrefixX86(T, src, dst, predicate);
    }
    if (src.len - prefix.consumed >= 8) {
        const result = finishFilterBlocksX86(T, src, dst, prefix.consumed, prefix.written, predicate);
        return .{ .consumed = result.consumed, .written = result.written };
    }
    const tail = filterTinyBytesX86(T, src[prefix.consumed..], dst[prefix.written..], predicate);
    return .{ .consumed = prefix.consumed + tail.consumed, .written = prefix.written + tail.written };
}

noinline fn finishFilterBlocksX86(
    comptime T: type,
    src: []const T,
    dst: []T,
    consumed: usize,
    written: usize,
    comptime predicate: anytype,
) LongFilterResult {
    const result = filterBlocksX86(T, 32, src, dst, .{ .consumed = consumed, .written = written }, predicate, true);
    return .{ .consumed = result.consumed, .written = result.written };
}

inline fn filterTinyBytesX86(comptime T: type, src: []const T, dst: []T, comptime predicate: anytype) FilterResult {
    if (src.len <= 1)
        return if (src.len == 0) .{ .consumed = 0, .written = 0 } else filterOneByteX86(T, src[0], dst, predicate);
    return if (src.len >= 4) filterShortBytesX86(T, 4, src, dst, predicate) else filterShortBytesX86(T, 2, src, dst, predicate);
}

inline fn filterShortBytesX86(comptime T: type, comptime width: usize, src: []const T, dst: []T, comptime predicate: anytype) FilterResult {
    const x86 = @import("ops/compact_x86.zig");
    const D = blocks.Block(T, .{ .fixed = 16 });
    const values = x86.loadPair(T, width, src[0..width], src[src.len - width ..][0..width]);
    const head_mask: u32 = (1 << width) - 1;
    const tail_mask = head_mask << width;
    const full_mask = head_mask | tail_mask;
    const selected = x86.maskBits(D.N, predicate(D, values).lanes) & full_mask;
    if (selected == 0) return .{ .consumed = src.len, .written = 0 };
    if (selected == full_mask) {
        const count = @min(src.len, dst.len);
        x86.copyPartialBlock(T, 8, dst[0..count], src);
        return .{ .consumed = count, .written = count };
    }

    const overlap: u5 = @intCast(2 * width - src.len);
    if (dst.len <= 1) {
        const kept = (selected & head_mask) | ((selected >> overlap) & tail_mask);
        const first: usize = @ctz(kept);
        if (dst.len == 0) return .{ .consumed = first, .written = 0 };
        dst[0] = src[first];
        const after_first = kept & (kept - 1);
        return .{ .consumed = @min(src.len, @ctz(after_first)), .written = 1 };
    }

    // Keep original lane positions for compaction, discarding the repeated bytes.
    const physical: u8 = @truncate(selected & (head_mask | (tail_mask << overlap)));
    const control = @import("ops/compact_bytes.zig").permutations[physical];
    const count: usize = @popCount(physical);
    const written = @min(count, dst.len);
    var consumed = src.len;
    if (written != count) {
        // The first index beyond the writable prefix is the next input to retry.
        const next: usize = @as(u8, @truncate(control >> @as(u6, @intCast(8 * written))));
        consumed = if (next < width) next else next - overlap;
    }
    const low = @shuffle(T, values, undefined, [8]i32{ 0, 1, 2, 3, 4, 5, 6, 7 });
    x86.storeSelected8(T, dst[0..written], control, low);
    return .{ .consumed = consumed, .written = written };
}

inline fn filterBlocksX86(
    comptime T: type,
    comptime lanes: usize,
    src: []const T,
    dst: []T,
    prefix: FilterResult,
    comptime predicate: anytype,
    comptime copy_partial: bool,
) FilterResult {
    const x86 = @import("ops/compact_x86.zig");
    var consumed = prefix.consumed;
    var written = prefix.written;
    inline for (.{ 32, 16, 8 }) |width| {
        if (comptime width <= lanes) {
            const D = blocks.Block(T, .{ .fixed = width });
            const P = blocks.Block(T, .{ .fixed = @max(width, 16) });
            const full_mask: u32 = std.math.maxInt(@Int(.unsigned, width));
            while (src.len - consumed >= width) : (consumed += width) {
                const values = D.load(src[consumed..]);
                // Repeat the eight input bytes before the predicate so the
                // low movemask needs no vector padding or repacking.
                const input = if (comptime width == 8) std.simd.repeat(P.N, values) else values;
                const bits = x86.maskBits(P.N, predicate(P, input).lanes) & full_mask;
                const count = x86.tryStoreBits(T, width, dst[written..], bits, values) orelse {
                    if (copy_partial and bits == full_mask) {
                        // Every byte in the block is selected. The first unwritten byte follows the copy.
                        const tail = dst[written..];
                        x86.copyPartialBlock(T, width, tail, src[consumed..]);
                        return .{ .consumed = consumed + tail.len, .written = dst.len };
                    }
                    // Try the prefix of a mixed block at the next width.
                    break;
                };
                written += count;
            }
        }
    }
    const remaining = src.len - consumed;
    if (remaining < 8) {
        const tail = filterTinyBytesX86(T, src[consumed..], dst[written..], predicate);
        return .{ .consumed = consumed + tail.consumed, .written = written + tail.written };
    }
    return filterScalarBytesX86(T, src, dst, predicate, consumed, written);
}

inline fn filterOneByteX86(comptime T: type, value: T, dst: []T, comptime predicate: anytype) FilterResult {
    const D = blocks.Block(T, .{ .fixed = 8 });
    if (!predicate(D, D.splat(value)).lanes[0]) return .{ .consumed = 1, .written = 0 };
    if (dst.len == 0) return .{ .consumed = 0, .written = 0 };
    dst[0] = value;
    return .{ .consumed = 1, .written = 1 };
}

inline fn filterScalarBytesX86(
    comptime T: type,
    src: []const T,
    dst: []T,
    comptime predicate: anytype,
    src_offset: usize,
    dst_offset: usize,
) FilterResult {
    // Keep LLVM's native byte-mask representation for a single input.
    const S = blocks.Block(T, .{ .fixed = 8 });
    var consumed = src_offset;
    var written = dst_offset;
    while (consumed < src.len) : (consumed += 1) {
        if (predicate(S, S.splat(src[consumed])).lanes[0]) {
            if (written == dst.len) break;
            dst[written] = src[consumed];
            written += 1;
        }
    }
    return .{ .consumed = consumed, .written = written };
}

/// Stable resumable filtering. src and dst must not overlap.
/// Stops before the first matching element which cannot fit, including with empty dst.
pub fn filterInto(comptime T: type, src: []const T, dst: []T, comptime predicate: anytype) FilterResult {
    const x86 = @import("ops/compact_x86.zig");
    std.debug.assert(memory.disjoint(T, src, dst));
    const D = blocks.Block(T, .native);
    if (!@inComptime() and comptime x86.supported(T, D.N))
        return filterBytesX86(T, D.N, src, dst, predicate);
    const S = blocks.Block(T, .{ .fixed = 1 });
    var written: usize = 0;
    var chunks = D.chunks(src.len);
    while (chunks.full()) |chunk| {
        const values = chunk.load(src);
        const mask = predicate(D, values);
        if (mask.count() <= dst.len - written) {
            written += D.compressStore(dst[written..], mask, values);
        } else {
            const selected: [D.N]bool = mask.lanes;
            const scalars: [D.N]T = values;
            for (0..D.N) |lane| {
                if (selected[lane]) {
                    if (written == dst.len) return .{ .consumed = chunk.offset + lane, .written = written };
                    dst[written] = scalars[lane];
                    written += 1;
                }
            }
            unreachable;
        }
    }
    if (chunks.tail()) |tail| {
        for (tail.offset..src.len) |i| {
            if (predicate(S, S.splat(src[i])).any()) {
                if (written == dst.len) return .{ .consumed = i, .written = written };
                dst[written] = src[i];
                written += 1;
            }
        }
    }
    return .{ .consumed = src.len, .written = written };
}
