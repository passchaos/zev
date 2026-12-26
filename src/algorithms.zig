const std = @import("std");
const blocks = @import("block.zig");
const memory = @import("memory.zig");

/// Callbacks are comptime, lane-independent functions over a descriptor and vectors.
/// Output may exactly alias an input. Partial output/input overlap is a precondition violation.
pub fn map(comptime T: type, src: []const T, dst: []T, comptime transform: anytype) error{LengthMismatch}!void {
    if (src.len != dst.len) return error.LengthMismatch;
    memory.assertTransformAlias(T, src, dst);
    const D = blocks.Block(T, .native);
    const x86 = @import("ops/transform_x86.zig");
    if (!@inComptime() and comptime x86.supported(T, D.N)) {
        x86.map(T, src, dst, transform);
        return;
    }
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
    const x86 = @import("ops/transform_x86.zig");
    if (!@inComptime() and comptime x86.supported(T, D.N)) {
        x86.zip(T, a, b, dst, transform);
        return;
    }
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
    const wide = @import("ops/count_wide_x86.zig");
    if (!@inComptime() and comptime wide.supported(T, D.N)) return wide.count(T, src, predicate);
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
    const x86 = @import("ops/find_x86.zig");
    if (!@inComptime() and comptime x86.supported(T, D.N)) return x86.findFirst(T, src, predicate);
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

/// Stable resumable filtering. src and dst must not overlap.
/// Stops before the first matching element which cannot fit, including with empty dst.
pub fn filterInto(comptime T: type, src: []const T, dst: []T, comptime predicate: anytype) FilterResult {
    const x86 = @import("ops/compact_x86.zig");
    if (@inComptime() or std.debug.runtime_safety) std.debug.assert(memory.disjoint(T, src, dst));
    const D = blocks.Block(T, .native);
    if (!@inComptime() and comptime x86.supported(T, D.N)) {
        const result = @import("ops/filter_bytes_x86.zig").filter(T, D.N, src, dst, predicate);
        return .{ .consumed = result.consumed, .written = result.written };
    }
    const wide = @import("ops/filter_wide_x86.zig");
    if (!@inComptime() and comptime wide.supported(T, D.N)) {
        const result = wide.filter(T, src, dst, predicate);
        return .{ .consumed = result.consumed, .written = result.written };
    }
    const sse = @import("ops/filter_sse_x86.zig");
    if (!@inComptime() and comptime sse.supported(T, D.N)) {
        const result = sse.filter(T, src, dst, predicate);
        return .{ .consumed = result.consumed, .written = result.written };
    }
    const base_x86 = @import("ops/filter_baseline_x86.zig");
    if (!@inComptime() and comptime base_x86.supported(T, D.N)) {
        const result = base_x86.filter(T, src, dst, predicate);
        return .{ .consumed = result.consumed, .written = result.written };
    }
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
