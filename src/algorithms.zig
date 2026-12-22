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

inline fn copyKeptPrefix(comptime T: type, src: []const T, dst: []T, comptime predicate: anytype) usize {
    const D = blocks.Block(T, .{ .fixed = 32 });
    const width = 4 * D.N;
    const limit = @min(src.len, dst.len);
    var offset: usize = 0;
    while (limit - offset >= width) : (offset += width) {
        var values: [4]D.V = undefined;
        var kept = D.Mask.splat(true);
        inline for (&values, 0..) |*value, block| {
            value.* = D.load(src[offset + block * D.N ..]);
            kept = kept.andWith(predicate(D, value.*));
        }
        if (!kept.all()) break;
        inline for (values, 0..) |value, block| D.store(dst[offset + block * D.N ..], value);
    }
    return offset;
}

inline fn firstKeptInBatches(comptime T: type, src: []const T, comptime predicate: anytype) ?usize {
    const D = blocks.Block(T, .{ .fixed = 32 });
    const width = 4 * D.N;
    var offset: usize = 0;
    while (src.len - offset >= width) : (offset += width) {
        var masks: [4]D.Mask = undefined;
        var kept = D.Mask.splat(false);
        inline for (&masks, 0..) |*mask, block| {
            mask.* = predicate(D, D.load(src[offset + block * D.N ..]));
            kept = kept.orWith(mask.*);
        }
        if (kept.any()) {
            inline for (masks, 0..) |mask, block|
                if (mask.first()) |lane| return offset + block * D.N + lane;
            unreachable;
        }
    }
    return null;
}

inline fn filterBytesX86(comptime T: type, comptime lanes: usize, src: []const T, dst: []T, comptime predicate: anytype) FilterResult {
    // With one output slot, a tiny scalar scan can stop on the second match.
    if (src.len < 8 and (src.len < 4 or dst.len == 1)) {
        if (src.len == 1) return filterOneByteX86(T, src[0], dst, predicate);
        return filterScalarBytesX86(T, src, dst, predicate, 0, 0);
    }
    if (lanes == 32 and src.len >= 128) {
        @branchHint(.unlikely);
        return filterLongBytesX86(T, src, dst, predicate);
    }
    return filterBlocksX86(T, lanes, src, dst, predicate, false);
}

noinline fn filterLongBytesX86(comptime T: type, src: []const T, dst: []T, comptime predicate: anytype) FilterResult {
    const D = blocks.Block(T, .{ .fixed = 32 });
    var consumed: usize = 0;
    var written: usize = 0;
    const scan_dropped = dst.len == 0 or (dst.len >= 128 and !predicate(D, D.load(src)).any());
    if (scan_dropped) {
        const full = src.len - src.len % 128;
        if (firstKeptInBatches(T, src[0..full], predicate)) |first| {
            if (dst.len == 0) return .{ .consumed = first, .written = 0 };
            consumed = first - first % D.N;
        } else {
            consumed = full;
        }
    } else if (dst.len >= 128) {
        consumed = copyKeptPrefix(T, src, dst, predicate);
        written = consumed;
    }
    if (consumed == src.len) return .{ .consumed = consumed, .written = written };
    const tail = filterBlocksX86(T, D.N, src[consumed..], dst[written..], predicate, true);
    return .{ .consumed = consumed + tail.consumed, .written = written + tail.written };
}

inline fn filterShortBytesX86(comptime T: type, src: []const T, dst: []T, comptime predicate: anytype) FilterResult {
    const x86 = @import("ops/compact_x86.zig");
    const D = blocks.Block(T, .{ .fixed = 16 });
    const values = x86.loadShort(T, src);
    const selected = x86.maskBits(D.N, predicate(D, values).lanes);
    if (selected == 0) return .{ .consumed = src.len, .written = 0 };
    if (selected == 0xffff) {
        const count = @min(src.len, dst.len);
        x86.copyPartialBlock(T, 8, dst[0..count], src);
        return .{ .consumed = count, .written = count };
    }

    const active = (@as(u32, 1) << @as(u5, @intCast(src.len))) - 1;
    // Padding duplicates lane zero, so a nonempty selection has an active bit.
    var kept = selected & active;
    const first: usize = @ctz(kept);
    if (dst.len == 0) return .{ .consumed = first, .written = 0 };
    const after_first = kept & (kept - 1);
    if (after_first == 0 or dst.len == 1) {
        dst[0] = src[first];
        return .{ .consumed = if (after_first == 0) src.len else @ctz(after_first), .written = 1 };
    }

    var consumed = src.len;
    if (@popCount(kept) > dst.len) {
        var remaining = kept;
        for (0..dst.len) |_| remaining &= remaining - 1;
        consumed = @ctz(remaining);
        kept ^= remaining;
    }
    const low = @shuffle(T, values, undefined, [8]i32{ 0, 1, 2, 3, 4, 5, 6, 7 });
    const written = x86.tryStoreBits(T, 8, dst, kept, low) orelse unreachable;
    return .{ .consumed = consumed, .written = written };
}

inline fn filterBlocksX86(
    comptime T: type,
    comptime lanes: usize,
    src: []const T,
    dst: []T,
    comptime predicate: anytype,
    comptime copy_partial: bool,
) FilterResult {
    const x86 = @import("ops/compact_x86.zig");
    var consumed: usize = 0;
    var written: usize = 0;
    inline for (.{ 32, 16, 8 }) |width| {
        if (comptime width <= lanes) {
            const D = blocks.Block(T, .{ .fixed = width });
            while (src.len - consumed >= width) : (consumed += width) {
                const values = D.load(src[consumed..]);
                const mask = predicate(D, values);
                const count = x86.tryStore(T, width, dst[written..], mask.lanes, values) orelse {
                    if (copy_partial and mask.all()) {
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
    if (remaining == 0) return .{ .consumed = consumed, .written = written };
    if (remaining == 1) {
        const tail = filterOneByteX86(T, src[consumed], dst[written..], predicate);
        return .{ .consumed = consumed + tail.consumed, .written = written + tail.written };
    }
    if (remaining >= 4 and remaining < 8) {
        const tail = filterShortBytesX86(T, src[consumed..], dst[written..], predicate);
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
    const std = @import("std");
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
