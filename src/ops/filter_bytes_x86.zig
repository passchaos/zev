const std = @import("std");
const builtin = @import("builtin");
const blocks = @import("../block.zig");
const compact_bytes = @import("compact_bytes.zig");
const x86 = @import("compact_x86.zig");

const has_bmi = std.Target.x86.featureSetHas(builtin.cpu.features, .bmi);

// LLVM lowers the packed pair as an integer without stack struct temporaries.
pub const PackedFilterResult = packed struct { consumed: usize, written: usize };

inline fn ctzNonZero(bits: u32) usize {
    if (comptime has_bmi) return @as(usize, @ctz(bits));
    return asm ("bsfl %[bits], %[idx]"
        : [idx] "=r" (-> u32),
        : [bits] "r" (bits),
    );
}

inline fn filterBatchPrefix(comptime T: type, src: []const T, dst: []T, comptime predicate: anytype) PackedFilterResult {
    const D = blocks.Block(T, .{ .fixed = 32 });
    const width = 4 * D.N;
    const limit = @min(src.len, dst.len);
    var offset: usize = 0;
    while (limit - offset >= width) : (offset += width) {
        var values: [4]D.V = undefined;
        var masks: [4]D.Mask = undefined;
        inline for (&values, &masks, 0..) |*value, *mask, block| {
            value.* = D.load(src[offset + block * D.N ..]);
            mask.* = predicate(D, value.*);
        }
        const all_kept = masks[0].andWith(masks[1]).andWith(masks[2].andWith(masks[3]));
        if (x86.maskBits(32, all_kept.lanes) != 0xffffffff) {
            const any_kept = masks[0].orWith(masks[1]).orWith(masks[2].orWith(masks[3]));
            if (x86.maskBits(32, any_kept.lanes) == 0) {
                const start = offset + width;
                if (src.len - start < width) return .{ .consumed = start, .written = offset };
                const end = src.len - src.len % width;
                const first = firstKeptInBatches(T, src, start, predicate, false) orelse end;
                return .{ .consumed = first, .written = offset };
            }
            inline for (masks, 0..) |mask, block| {
                if (x86.maskBits(32, mask.lanes) != 0)
                    return .{ .consumed = offset + block * D.N, .written = offset };
            }
            unreachable;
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
        inline for (&masks, 0..) |*mask, block| {
            mask.* = predicate(D, D.load(src[offset + block * D.N ..]));
        }
        const kept = masks[0].orWith(masks[1]).orWith(masks[2].orWith(masks[3]));
        if (x86.maskBits(32, kept.lanes) != 0) {
            inline for (masks, 0..) |mask, block| {
                const bits = x86.maskBits(32, mask.lanes);
                if (bits != 0) return offset + block * D.N + if (exact_lane) ctzNonZero(bits) else 0;
            }
            unreachable;
        }
    }
    return null;
}

inline fn appendOneByte(comptime T: type, value: T, dst: []T, consumed: usize, written: usize, comptime predicate: anytype) PackedFilterResult {
    const D = blocks.Block(T, .{ .fixed = 8 });
    if (predicate(D, D.splat(value)).lanes[0]) {
        if (written < dst.len) {
            dst[written] = value;
            return .{ .consumed = consumed + 1, .written = written + 1 };
        }
        return .{ .consumed = consumed, .written = written };
    }
    return .{ .consumed = consumed + 1, .written = written };
}

inline fn filterSub32Tail(comptime T: type, comptime lanes: usize, src: []const T, dst: []T, consumed_in: usize, written_in: usize, comptime predicate: anytype) PackedFilterResult {
    var consumed = consumed_in;
    var written = written_in;

    if (comptime lanes >= 16) {
        const D = blocks.Block(T, .{ .fixed = 16 });
        while (src.len - consumed >= 16) {
            const values = D.load(src[consumed..]);
            const bits = x86.maskBits(16, predicate(D, values).lanes);
            if (bits == 0xffff) {
                if (dst.len - written < 16) {
                    @branchHint(.unlikely);
                    const tail = dst[written..];
                    x86.copyPartialBlock(T, 16, tail, src[consumed..]);
                    return .{ .consumed = consumed + tail.len, .written = dst.len };
                }
                dst[written..][0..16].* = values;
                written += 16;
            } else if (bits != 0) {
                const count: usize = @popCount(bits);
                if (dst.len - written < count) {
                    @branchHint(.unlikely);
                    return finishPartialMixedBlock(T, 16, dst, consumed, written, bits, values);
                }
                x86.storeMixedBitsOutOfLine(T, 16, dst.ptr + written, bits, count, values);
                written += count;
            }
            consumed += 16;
            if (comptime lanes > 16) break;
        }
        if (consumed == src.len) return .{ .consumed = consumed, .written = written };
    }

    {
        const D = blocks.Block(T, .{ .fixed = 8 });
        const P = blocks.Block(T, .{ .fixed = 16 });
        while (src.len - consumed >= 8) {
            const values = D.load(src[consumed..]);
            const bits = x86.maskBits(16, predicate(P, std.simd.repeat(16, values)).lanes) & 0xff;
            if (bits == 0xff) {
                if (dst.len - written < 8) {
                    @branchHint(.unlikely);
                    const tail = dst[written..];
                    x86.copyPartialBlock(T, 8, tail, src[consumed..]);
                    return .{ .consumed = consumed + tail.len, .written = dst.len };
                }
                dst[written..][0..8].* = values;
                written += 8;
            } else if (bits != 0) {
                const count: usize = @popCount(bits);
                if (dst.len - written < count) {
                    @branchHint(.unlikely);
                    return finishPartialMixedBlock(T, 8, dst, consumed, written, bits, values);
                }
                x86.storeSelectedNonEmptyShort(T, dst[written..][0..count], compact_bytes.permutations[bits], values);
                written += count;
            }
            consumed += 8;
            if (comptime lanes > 8) break;
        }
    }

    const remaining = src.len - consumed;
    if (remaining == 0) return .{ .consumed = consumed, .written = written };
    if (remaining == 1) return appendOneByte(T, src[consumed], dst, consumed, written, predicate);
    const tail = filterShortRange(T, src[consumed..], dst[written..], predicate);
    return .{ .consumed = consumed + tail.consumed, .written = written + tail.written };
}

// Keep the 32-byte mixed-block loop out-of-line so it keeps a full register file with zero per-iteration spills
// while keeping the main entry compact for short, batch-aligned, and 1..7-byte tail cases.
noinline fn finishLongTail(
    comptime T: type,
    src: []const T,
    dst: []T,
    consumed_in: usize,
    written_in: usize,
    comptime predicate: anytype,
) PackedFilterResult {
    const D = blocks.Block(T, .{ .fixed = 32 });
    var consumed = consumed_in;
    var written = written_in;
    while (src.len - consumed >= 32) : (consumed += 32) {
        const values = D.load(src[consumed..]);
        const bits = x86.maskBits(32, predicate(D, values).lanes);
        if (bits == 0xffffffff) {
            @branchHint(.likely);
            if (dst.len - written < 32) {
                @branchHint(.unlikely);
                const tail = dst[written..];
                x86.copyPartialBlock(T, 32, tail, src[consumed..]);
                return .{ .consumed = consumed + tail.len, .written = dst.len };
            }
            dst[written..][0..32].* = values;
            written += 32;
        } else if (bits != 0) {
            const count: usize = @popCount(bits);
            if (dst.len - written < count) {
                @branchHint(.unlikely);
                return finishPartialMixedBlock(T, 32, dst, consumed, written, bits, values);
            }
            x86.storeMixedBitsInline(T, 32, dst[written..], bits, count, values);
            written += count;
        }
    }
    const rem32 = src.len - consumed;
    if (rem32 == 0) return .{ .consumed = consumed, .written = written };
    if (rem32 == 1) return appendOneByte(T, src[consumed], dst, consumed, written, predicate);
    if (rem32 < 8) {
        const tail = filterShortRange(T, src[consumed..], dst[written..], predicate);
        return .{ .consumed = consumed + tail.consumed, .written = written + tail.written };
    }
    return filterSub32Tail(T, 32, src, dst, consumed, written, predicate);
}

pub inline fn filter(comptime T: type, comptime lanes: usize, src: []const T, dst: []T, comptime predicate: anytype) PackedFilterResult {
    if (src.len < 8) return filterTiny(T, src, dst, predicate);
    var consumed: usize = 0;
    var written: usize = 0;

    short_tail: {
        if (comptime lanes == 32) {
            if (src.len >= 32) {
                const D = blocks.Block(T, .{ .fixed = 32 });
                if (src.len < 64) {
                    // Single 32-byte block avoids loop setup and preheader spills.
                    const values = D.load(src[0..]);
                    const bits = x86.maskBits(32, predicate(D, values).lanes);
                    if (bits == 0xffffffff) {
                        @branchHint(.likely);
                        if (dst.len < 32) {
                            @branchHint(.unlikely);
                            x86.copyPartialBlock(T, 32, dst, src);
                            return .{ .consumed = dst.len, .written = dst.len };
                        }
                        dst[0..32].* = values;
                        written = 32;
                    } else if (bits != 0) {
                        const count: usize = @popCount(bits);
                        if (dst.len < count) {
                            @branchHint(.unlikely);
                            return finishPartialMixedBlock(T, 32, dst, 0, 0, bits, values);
                        }
                        x86.storeMixedBitsOutOfLine(T, 32, dst.ptr, bits, count, values);
                        written = count;
                    }
                    consumed = 32;
                    const rem32 = src.len - 32;
                    if (rem32 == 0) return .{ .consumed = 32, .written = written };
                    if (rem32 == 1) return appendOneByte(T, src[32], dst, 32, written, predicate);
                    if (rem32 < 8) break :short_tail;
                } else {
                    if (src.len >= 128) {
                        if (dst.len == 0) {
                            if (firstKeptInBatches(T, src, 0, predicate, true)) |first| return .{ .consumed = first, .written = 0 };
                            consumed = src.len - src.len % 128;
                        } else if (dst.len >= 128) {
                            const prefix = filterBatchPrefix(T, src, dst, predicate);
                            consumed = prefix.consumed;
                            written = prefix.written;
                            if (written == dst.len and src.len - consumed >= 128) {
                                if (firstKeptInBatches(T, src, consumed, predicate, true)) |first| return .{ .consumed = first, .written = written };
                                consumed = src.len - (src.len - consumed) % 128;
                            }
                        }
                        const after_batch = src.len - consumed;
                        if (after_batch == 0) return .{ .consumed = consumed, .written = written };
                        if (after_batch == 1) return appendOneByte(T, src[consumed], dst, consumed, written, predicate);
                        if (after_batch < 8) break :short_tail;
                        if (after_batch >= 32) return finishLongTail(T, src, dst, consumed, written, predicate);
                    } else if (dst.len >= 64) {
                        // Two-block parallel check for 64..127-byte inputs avoids loop preheader overhead when all kept.
                        const v0 = D.load(src[0..]);
                        const v1 = D.load(src[32..]);
                        const m0 = predicate(D, v0);
                        const m1 = predicate(D, v1);
                        if (x86.maskBits(32, m0.andWith(m1).lanes) == 0xffffffff) {
                            D.store(dst[0..], v0);
                            D.store(dst[32..], v1);
                            consumed = 64;
                            written = 64;
                            const after_64 = src.len - 64;
                            if (after_64 == 0) return .{ .consumed = 64, .written = 64 };
                            if (after_64 == 1) return appendOneByte(T, src[64], dst, 64, 64, predicate);
                            if (after_64 < 8) break :short_tail;
                            if (after_64 >= 32) return finishLongTail(T, src, dst, 64, 64, predicate);
                        } else {
                            return finishLongTail(T, src, dst, 0, 0, predicate);
                        }
                    } else {
                        return finishLongTail(T, src, dst, 0, 0, predicate);
                    }
                }
            }
        }
        return filterSub32Tail(T, lanes, src, dst, consumed, written, predicate);
    }

    const tail = filterShortRange(T, src[consumed..], dst[written..], predicate);
    return .{ .consumed = consumed + tail.consumed, .written = written + tail.written };
}

inline fn filterTiny(comptime T: type, src: []const T, dst: []T, comptime predicate: anytype) PackedFilterResult {
    if (src.len <= 1)
        return if (src.len == 0) .{ .consumed = 0, .written = 0 } else appendOneByte(T, src[0], dst, 0, 0, predicate);
    return filterShortRange(T, src, dst, predicate);
}

inline fn filterShortRange(comptime T: type, src: []const T, dst: []T, comptime predicate: anytype) PackedFilterResult {
    return if (src.len >= 4) filterShortBytes(T, 4, src, dst, predicate) else filterShortBytes(T, 2, src, dst, predicate);
}

inline fn filterShortBytes(comptime T: type, comptime width: usize, src: []const T, dst: []T, comptime predicate: anytype) PackedFilterResult {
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
    if (width == 2) {
        // Mixed 2..3 byte inputs keep 1 or 2 bytes; scalar indexing avoids table lookup and PSHUFB.
        const kept = (selected & head_mask) | ((selected >> overlap) & tail_mask);
        const first: usize = ctzNonZero(kept);
        if (dst.len == 0) return .{ .consumed = first, .written = 0 };
        dst[0] = src[first];
        const after_first = kept & (kept - 1);
        if (after_first == 0) return .{ .consumed = src.len, .written = 1 };
        const second: usize = ctzNonZero(after_first);
        if (dst.len == 1) return .{ .consumed = second, .written = 1 };
        dst[1] = src[second];
        return .{ .consumed = src.len, .written = 2 };
    }

    if (dst.len <= 1) {
        const kept = (selected & head_mask) | ((selected >> overlap) & tail_mask);
        const first: usize = ctzNonZero(kept);
        if (dst.len == 0) return .{ .consumed = first, .written = 0 };
        dst[0] = src[first];
        const after_first = kept & (kept - 1);
        const next_idx: usize = if (comptime has_bmi) @ctz(after_first) else if (after_first == 0) 32 else ctzNonZero(after_first);
        return .{ .consumed = @min(src.len, next_idx), .written = 1 };
    }

    // Keep original lane positions for compaction, discarding the repeated bytes.
    const physical: u8 = @truncate(selected & (head_mask | (tail_mask << overlap)));
    if (physical == 0) unreachable;
    const control = compact_bytes.permutations[physical];
    const count: usize = @popCount(physical);
    const written = @min(count, dst.len);
    var consumed = src.len;
    if (written != count) {
        // The first index beyond the writable prefix is the next input to retry.
        const next: usize = @as(u8, @truncate(control >> @as(u6, @intCast(8 * written))));
        consumed = if (next < width) next else next - overlap;
    }
    const low = @shuffle(T, values, undefined, [8]i32{ 0, 1, 2, 3, 4, 5, 6, 7 });
    x86.storeSelectedNonEmptyShort(T, dst[0..written], control, low);
    return .{ .consumed = consumed, .written = written };
}

// Capacity ran out inside a mixed vector block whose lanes and bitmask are already computed.
noinline fn finishPartialMixedBlock(
    comptime T: type,
    comptime width: usize,
    dst: []T,
    consumed_in: usize,
    written_in: usize,
    bits: u32,
    values: @Vector(width, T),
) PackedFilterResult {
    std.debug.assert(bits != 0 and dst.len - written_in < @popCount(bits));
    const perms = compact_bytes.permutations;
    var consumed = consumed_in;
    var written = written_in;
    var rem_cap = dst.len - written;
    if (rem_cap == 0) return .{ .consumed = consumed + ctzNonZero(bits), .written = written };
    const groups: [width / 8]@Vector(8, T) = @bitCast(values);
    inline for (groups, 0..) |group_vec, g| {
        const gb: u8 = @truncate(bits >> (g * 8));
        if (gb != 0) {
            const gc: usize = @popCount(gb);
            const control = perms[gb];
            if (gc > rem_cap) {
                if (rem_cap != 0) x86.storeSelectedNonEmptyShort(T, dst[written..][0..rem_cap], control, group_vec);
                const next_lane: usize = @as(u8, @truncate(control >> @as(u6, @intCast(8 * rem_cap))));
                return .{ .consumed = consumed + next_lane, .written = dst.len };
            }
            if (gb == 0xff) {
                dst[written..][0..8].* = group_vec;
            } else {
                x86.storeSelectedNonEmptyShort(T, dst[written..][0..gc], control, group_vec);
            }
            written += gc;
            rem_cap -= gc;
        }
        consumed += 8;
    }
    unreachable;
}
