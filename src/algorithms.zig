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
    // Evaluate one input at a time while keeping LLVM's native byte-mask representation.
    const S = blocks.Block(T, .{ .fixed = 8 });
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
