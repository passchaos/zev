const std = @import("std");
const blocks = @import("../block.zig");
const compact_bytes = @import("compact_bytes.zig");
const x86 = @import("compact_x86.zig");
const short = @import("filter_bytes_short_x86.zig");

pub const PackedFilterResult = short.PackedFilterResult;

inline fn firstKeptInBatches(comptime T: type, src: []const T, start: usize, comptime predicate: anytype, comptime exact_lane: bool) ?usize {
    const D = blocks.Block(T, .{ .fixed = 32 });
    var offset = start;
    while (src.len - offset >= 128) : (offset += 128) {
        var masks: [4]D.Mask = undefined;
        inline for (&masks, 0..) |*mask, block| {
            mask.* = predicate(D, D.load(src[offset + block * 32 ..]));
        }
        if (x86.maskBits(32, masks[0].orWith(masks[1]).orWith(masks[2].orWith(masks[3])).lanes) != 0) {
            inline for (masks, 0..) |mask, block| {
                const bits = x86.maskBits(32, mask.lanes);
                if (bits != 0) return offset + block * 32 + if (exact_lane) short.ctzNonZero(bits) else 0;
            }
            unreachable;
        }
    }
    return null;
}

inline fn storeVec32Unmasked(comptime T: type, out: [*]T, bits: u32, values: @Vector(32, T)) void {
    const perms = compact_bytes.permutations;
    const b0: u8 = @truncate(bits);
    const b1: u8 = @truncate(bits >> 8);
    const b2: u8 = @truncate(bits >> 16);
    const b3: u8 = @truncate(bits >> 24);
    const indices: @Vector(4, u64) = .{ perms[b0], perms[b1], perms[b2], perms[b3] };
    const half_off: @Vector(4, u64) = .{ 0, 0x0808080808080808, 0, 0x0808080808080808 };
    const compacted: [4]u64 = @bitCast(x86.shuffleBytes(32, @bitCast(values), @bitCast(indices | half_off)));
    const bytes: [*]u8 = @ptrCast(out);
    std.mem.writeInt(u64, bytes[0..8], compacted[0], .little);
    const n0: usize = @popCount(b0);
    std.mem.writeInt(u64, (bytes + n0)[0..8], compacted[1], .little);
    const n1 = n0 + @popCount(b1);
    std.mem.writeInt(u64, (bytes + n1)[0..8], compacted[2], .little);
    const n2 = n1 + @popCount(b2);
    std.mem.writeInt(u64, (bytes + n2)[0..8], compacted[3], .little);
}

inline fn copyExactFromStage(comptime T: type, dst_ptr: [*]T, stage_ptr: [*]const T, len: usize) void {
    const D = blocks.Block(T, .{ .fixed = 32 });
    if (len >= 32) {
        var off: usize = 0;
        while (len - off >= 32) : (off += 32) {
            D.store((dst_ptr + off)[0..32], D.load((stage_ptr + off)[0..32]));
        }
        if (off != len) D.store((dst_ptr + len - 32)[0..32], D.load((stage_ptr + len - 32)[0..32]));
        return;
    }
    x86.copyPartialBlock(T, 32, dst_ptr[0..len], stage_ptr[0..len]);
}

noinline fn filterBulkStaged(
    comptime T: type,
    src: []const T,
    dst: []T,
    consumed_in: usize,
    written_in: usize,
    first_bits: u32,
    first_values: @Vector(32, T),
    comptime predicate: anytype,
) PackedFilterResult {
    const D = blocks.Block(T, .{ .fixed = 32 });
    const stage_flush = 224;
    var stage_buf: [256 + 16]T align(32) = undefined;
    const stage: [*]T = &stage_buf;

    var consumed = consumed_in;
    var written = written_in;
    const c0: usize = @popCount(first_bits);
    if (c0 > dst.len - written) {
        return short.finishPartialMixedBlock(T, 32, src.ptr + consumed, dst, consumed, written, first_bits, first_values);
    }
    storeVec32Unmasked(T, stage, first_bits, first_values);
    var staged: usize = c0;
    consumed += 32;

    while (src.len - consumed >= 32) {
        if (staged >= stage_flush) {
            copyExactFromStage(T, dst.ptr + written, stage, staged);
            written += staged;
            staged = 0;
        }
        const values = D.load(src[consumed..]);
        const bits = x86.maskBits(32, predicate(D, values).lanes);
        if (bits == 0xffffffff) {
            if (staged != 0) {
                copyExactFromStage(T, dst.ptr + written, stage, staged);
                written += staged;
                staged = 0;
            }
            if (dst.len - written < 32) {
                const tail = dst[written..];
                if (tail.len != 0) x86.copyPartialBlock(T, 32, tail, src[consumed..]);
                return .{ .consumed = consumed + tail.len, .written = dst.len };
            }
            dst[written..][0..32].* = values;
            written += 32;
            consumed += 32;
            continue;
        }
        const count: usize = @popCount(bits);
        if (staged + count > dst.len - written) {
            @branchHint(.unlikely);
            if (staged != 0) {
                copyExactFromStage(T, dst.ptr + written, stage, staged);
                written += staged;
            }
            return short.finishPartialMixedBlock(T, 32, src.ptr + consumed, dst, consumed, written, bits, values);
        }
        storeVec32Unmasked(T, stage + staged, bits, values);
        staged += count;
        consumed += 32;
    }

    if (staged != 0) {
        copyExactFromStage(T, dst.ptr + written, stage, staged);
        written += staged;
    }
    if (written == dst.len and consumed < src.len) {
        return .{ .consumed = consumed + short.findFirst32(T, src[consumed..], predicate), .written = written };
    }
    return finishLongTail(T, src, dst, consumed, written, predicate);
}

// Pure leaf inner loop (zero extra loop GPRs -> zero spills inside `storeMixedBitsInline`, matching HEAD on `lzfse_v1`).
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

    if (src.len - consumed >= 256 and dst.len - written >= 128) {
        const v0 = D.load(src[consumed..]);
        const b0 = x86.maskBits(32, predicate(D, v0).lanes);
        if (b0 != 0 and b0 != 0xffffffff) {
            if (x86.maskBits(32, predicate(D, D.load(src[consumed + 32 ..])).lanes) != 0xffffffff) {
                return filterBulkStaged(T, src, dst, consumed, written, b0, v0, predicate);
            }
        }
    }

    while (src.len - consumed >= 32) : (consumed += 32) {
        const values = D.load(src[consumed..]);
        const bits = x86.maskBits(32, predicate(D, values).lanes);
        if (bits == 0xffffffff) {
            @branchHint(.likely);
            if (dst.len - written < 32) {
                @branchHint(.unlikely);
                const tail = dst[written..];
                if (tail.len != 0) x86.copyPartialBlock(T, 32, tail, src[consumed..]);
                return .{ .consumed = consumed + tail.len, .written = dst.len };
            }
            dst[written..][0..32].* = values;
            written += 32;
        } else if (bits != 0) {
            const count: usize = @popCount(bits);
            if (dst.len - written < count) {
                @branchHint(.unlikely);
                return short.finishPartialMixedBlock(T, 32, src.ptr + consumed, dst, consumed, written, bits, values);
            }
            x86.storeMixedBitsInline(T, 32, dst[written..], bits, count, values);
            written += count;
        }
    }

    const rem32 = src.len - consumed;
    if (rem32 == 0) return .{ .consumed = consumed, .written = written };
    if (rem32 == 1) return short.appendOneByte(T, src[consumed], dst, consumed, written, predicate);
    if (rem32 < 8) {
        const tail = short.filterShortRange(T, src[consumed..], dst[written..], predicate);
        return .{ .consumed = consumed + tail.consumed, .written = written + tail.written };
    }
    return short.filterSub32Tail(T, 32, src, dst, consumed, written, predicate);
}

noinline fn filterLargeBatches(comptime T: type, src: []const T, dst: []T, comptime predicate: anytype) PackedFilterResult {
    const D = blocks.Block(T, .{ .fixed = 32 });
    const limit = @min(src.len, dst.len);
    var offset: usize = 0;
    while (limit - offset >= 128) {
        var values: [4]D.V = undefined;
        var masks: [4]D.Mask = undefined;
        inline for (&values, &masks, 0..) |*value, *mask, block| {
            value.* = D.load(src[offset + block * 32 ..]);
            mask.* = predicate(D, value.*);
        }
        if (x86.maskBits(32, masks[0].andWith(masks[1]).andWith(masks[2].andWith(masks[3])).lanes) != 0xffffffff) {
            if (x86.maskBits(32, masks[0].orWith(masks[1]).orWith(masks[2].orWith(masks[3])).lanes) == 0) {
                const first = short.scanEmptyAligned(T, src, offset + 128, predicate);
                if (first == src.len or offset == dst.len) return .{ .consumed = first, .written = offset };
                return finishLongTail(T, src, dst, first, offset, predicate);
            }
            inline for (values, masks, 0..) |val, mask, block| {
                const pos = offset + block * 32;
                if (x86.maskBits(32, mask.lanes) == 0xffffffff) {
                    D.store(dst[pos..], val);
                } else {
                    return finishLongTail(T, src, dst, pos, pos, predicate);
                }
            }
            unreachable;
        }
        inline for (values, 0..) |value, block| D.store(dst[offset + block * 32 ..], value);
        offset = if (offset == 0) 128 - (@intFromPtr(dst.ptr) & 63) else offset + 128;
    }
    return finishLongTail(T, src, dst, offset, offset, predicate);
}

inline fn filterBatchPrefix(comptime T: type, src: []const T, dst: []T, comptime predicate: anytype) PackedFilterResult {
    const D = blocks.Block(T, .{ .fixed = 32 });
    const limit = @min(src.len, dst.len);
    var offset: usize = 0;
    while (limit - offset >= 128) : (offset += 128) {
        var values: [4]D.V = undefined;
        var masks: [4]D.Mask = undefined;
        inline for (&values, &masks, 0..) |*value, *mask, block| {
            value.* = D.load(src[offset + block * 32 ..]);
            mask.* = predicate(D, value.*);
        }
        if (x86.maskBits(32, masks[0].andWith(masks[1]).andWith(masks[2].andWith(masks[3])).lanes) != 0xffffffff) {
            if (x86.maskBits(32, masks[0].orWith(masks[1]).orWith(masks[2].orWith(masks[3])).lanes) == 0) {
                const start = offset + 128;
                if (src.len - start < 128) return .{ .consumed = start, .written = offset };
                const end = src.len - src.len % 128;
                const first = firstKeptInBatches(T, src, start, predicate, false) orelse end;
                return .{ .consumed = first, .written = offset };
            }
            inline for (masks, 0..) |mask, block| {
                if (x86.maskBits(32, mask.lanes) != 0)
                    return .{ .consumed = offset + block * 32, .written = offset };
            }
            unreachable;
        }
        inline for (values, 0..) |value, block| D.store(dst[offset + block * 32 ..], value);
    }
    return .{ .consumed = offset, .written = offset };
}

pub inline fn filter(comptime T: type, comptime lanes: usize, src: []const T, dst: []T, comptime predicate: anytype) PackedFilterResult {
    if (src.len < 8) return short.filterTiny(T, src, dst, predicate);
    var consumed: usize = 0;
    var written: usize = 0;

    short_tail: {
        long_tail: {
            sub32_tail: {
                if (comptime lanes == 32) {
                    if (src.len >= 32) {
                        const D = blocks.Block(T, .{ .fixed = 32 });
                        small_cap: {
                            if (src.len < 64) {
                                const values = D.load(src[0..]);
                                const bits = x86.maskBits(32, predicate(D, values).lanes);
                                if (bits == 0xffffffff) {
                                    @branchHint(.likely);
                                    if (dst.len < 32) {
                                        @branchHint(.unlikely);
                                        if (dst.len != 0) x86.copyPartialBlock(T, 32, dst, src);
                                        return .{ .consumed = dst.len, .written = dst.len };
                                    }
                                    dst[0..32].* = values;
                                    written = 32;
                                } else if (bits != 0) {
                                    const count: usize = @popCount(bits);
                                    if (dst.len < count) {
                                        @branchHint(.unlikely);
                                        return short.finishPartialMixedBlock(T, 32, src.ptr, dst, 0, 0, bits, values);
                                    }
                                    x86.storeMixedBitsOutOfLine(T, 32, dst.ptr, bits, count, values);
                                    written = count;
                                }
                                consumed = 32;
                            } else if (src.len >= 128) {
                                if (dst.len >= 128) {
                                    if (@min(src.len, dst.len) >= 2048) return filterLargeBatches(T, src, dst, predicate);
                                    const prefix = filterBatchPrefix(T, src, dst, predicate);
                                    consumed = prefix.consumed;
                                    written = prefix.written;
                                    if (written == dst.len and src.len - consumed >= 128) {
                                        if (firstKeptInBatches(T, src, consumed, predicate, true)) |first| return .{ .consumed = first, .written = written };
                                        consumed = src.len - (src.len - consumed) % 128;
                                    }
                                } else if (dst.len == 0) {
                                    const b0 = x86.maskBits(32, predicate(D, D.load(src[0..])).lanes);
                                    if (b0 != 0) return .{ .consumed = short.ctzNonZero(b0), .written = 0 };
                                    if (src.len >= 2048) return .{ .consumed = short.findFirst32(T, src, predicate), .written = 0 };
                                    if (firstKeptInBatches(T, src, 0, predicate, true)) |first| return .{ .consumed = first, .written = 0 };
                                    consumed = src.len - src.len % 128;
                                } else if (dst.len > 64) {
                                    const v0 = D.load(src[0..]);
                                    const v1 = D.load(src[32..]);
                                    const v2 = D.load(src[64..]);
                                    const v3 = D.load(src[96..]);
                                    if (x86.maskBits(32, predicate(D, v0).andWith(predicate(D, v1)).andWith(predicate(D, v2).andWith(predicate(D, v3))).lanes) == 0xffffffff) {
                                        D.store(dst[0..], v0);
                                        D.store(dst[32..], v1);
                                        D.store(dst[dst.len - 64 ..], D.load(src[dst.len - 64 ..]));
                                        D.store(dst[dst.len - 32 ..], D.load(src[dst.len - 32 ..]));
                                        return .{ .consumed = dst.len, .written = dst.len };
                                    }
                                    break :long_tail;
                                } else {
                                    break :small_cap;
                                }
                            } else if (dst.len >= 64) {
                                const v0 = D.load(src[0..]);
                                const v1 = D.load(src[32..]);
                                const m0 = predicate(D, v0);
                                const m1 = predicate(D, v1);
                                if (x86.maskBits(32, m0.andWith(m1).lanes) == 0xffffffff) {
                                    D.store(dst[0..], v0);
                                    D.store(dst[32..], v1);
                                    consumed = 64;
                                    written = 64;
                                } else if (x86.maskBits(32, m0.orWith(m1).lanes) == 0) {
                                    consumed = 64;
                                    written = 0;
                                } else {
                                    break :long_tail;
                                }
                            } else {
                                break :small_cap;
                            }
                            const after = src.len - consumed;
                            if (after == 0) return .{ .consumed = consumed, .written = written };
                            if (after == 1) return short.appendOneByte(T, src[consumed], dst, consumed, written, predicate);
                            if (after < 8) break :short_tail;
                            if (after >= 32) break :long_tail;
                            break :sub32_tail;
                        }
                        const b0 = x86.maskBits(32, predicate(D, D.load(src[0..])).lanes);
                        if (dst.len == 0) {
                            if (b0 != 0) return .{ .consumed = short.ctzNonZero(b0), .written = 0 };
                            consumed = 32;
                            break :long_tail;
                        }
                        if (b0 == 0xffffffff and dst.len >= 4 and dst.len < 32) {
                            if (dst.len >= 16) {
                                dst[0..16].* = src[0..16].*;
                                dst[dst.len - 16 ..][0..16].* = src[dst.len - 16 ..][0..16].*;
                            } else if (dst.len > 8) {
                                dst[0..8].* = src[0..8].*;
                                dst[dst.len - 8 ..][0..8].* = src[dst.len - 8 ..][0..8].*;
                            } else {
                                dst[0..4].* = src[0..4].*;
                                dst[dst.len - 4 ..][0..4].* = src[dst.len - 4 ..][0..4].*;
                            }
                            return .{ .consumed = dst.len, .written = dst.len };
                        }
                        if (b0 != 0 and dst.len <= 2) {
                            const b1 = b0 & (b0 - 1);
                            if (b1 != 0) {
                                dst[0] = src[short.ctzNonZero(b0)];
                                if (dst.len == 1) return .{ .consumed = short.ctzNonZero(b1), .written = 1 };
                                const b2 = b1 & (b1 - 1);
                                if (b2 != 0) {
                                    dst[1] = src[short.ctzNonZero(b1)];
                                    return .{ .consumed = short.ctzNonZero(b2), .written = 2 };
                                }
                            }
                        }
                        break :long_tail;
                    }
                }
            }
            return short.filterSub32Tail(T, lanes, src, dst, consumed, written, predicate);
        }
        return finishLongTail(T, src, dst, consumed, written, predicate);
    }

    const tail = short.filterShortRange(T, src[consumed..], dst[written..], predicate);
    return .{ .consumed = consumed + tail.consumed, .written = written + tail.written };
}
