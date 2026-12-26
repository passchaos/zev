const std = @import("std");
const builtin = @import("builtin");
const blocks = @import("../block.zig");
const compact_bytes = @import("compact_bytes.zig");
const x86 = @import("compact_x86.zig");

pub const has_bmi = std.Target.x86.featureSetHas(builtin.cpu.features, .bmi);

// LLVM lowers the packed pair in RAX:RDX without stack struct temporaries.
pub const PackedFilterResult = packed struct { consumed: usize, written: usize };

pub inline fn ctzNonZero(bits: u32) usize {
    if (comptime has_bmi) return @as(usize, @ctz(bits));
    return asm ("bsfl %[bits], %[idx]"
        : [idx] "=r" (-> u32),
        : [bits] "r" (bits),
    );
}

pub inline fn appendOneByte(
    comptime T: type,
    value: T,
    dst: []T,
    consumed: usize,
    written: usize,
    comptime predicate: anytype,
) PackedFilterResult {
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

// For width == 4 (`4..7` bytes), pack two u32 loads in GPRs and move once to XMM,
// avoiding Port-5 vpinsrd + vpbroadcastq across 64B DSB boundaries while keeping loadPair for 2..3B.
pub inline fn filterShortBytes(
    comptime T: type,
    comptime width: usize,
    src: []const T,
    dst: []T,
    comptime predicate: anytype,
) PackedFilterResult {
    const D = blocks.Block(T, .{ .fixed = 16 });
    const values: @Vector(16, T) = if (width == 4) blk: {
        const lo: u64 = std.mem.readInt(u32, @ptrCast(src[0..4]), .little);
        const hi: u64 = std.mem.readInt(u32, @ptrCast(src[src.len - 4 ..][0..4]), .little);
        const pair64 = lo | (hi << 32);
        break :blk @bitCast(@Vector(2, u64){ pair64, pair64 });
    } else x86.loadPair(T, 2, src[0..2], src[src.len - 2 ..][0..2]);

    const head_mask: u32 = (1 << width) - 1;
    const tail_mask: u32 = head_mask << width;
    const full_mask: u32 = head_mask | tail_mask;
    const selected = x86.maskBits(16, predicate(D, values).lanes) & full_mask;
    if (selected == 0) return .{ .consumed = src.len, .written = 0 };
    if (selected == full_mask) {
        const count = @min(src.len, dst.len);
        x86.copyPartialBlock(T, 8, dst[0..count], src);
        return .{ .consumed = count, .written = count };
    }

    const overlap: u5 = @intCast(2 * width - src.len);
    if (width == 2 or dst.len <= 1) {
        const kept = (selected & head_mask) | ((selected >> overlap) & tail_mask);
        const first = ctzNonZero(kept);
        if (dst.len == 0) return .{ .consumed = first, .written = 0 };
        dst[0] = src[first];
        const after_first = kept & (kept - 1);
        if (width == 2) {
            if (after_first == 0) return .{ .consumed = src.len, .written = 1 };
            const second = ctzNonZero(after_first);
            if (dst.len == 1) return .{ .consumed = second, .written = 1 };
            dst[1] = src[second];
            return .{ .consumed = src.len, .written = 2 };
        }
        const next_idx: usize = if (comptime has_bmi)
            @ctz(after_first)
        else if (after_first == 0)
            32
        else
            ctzNonZero(after_first);
        return .{ .consumed = @min(src.len, next_idx), .written = 1 };
    }

    const physical: u8 = @truncate(selected & (head_mask | (tail_mask << overlap)));
    const control = compact_bytes.permutations[physical];
    const count: usize = @popCount(physical);
    const written = @min(count, dst.len);
    var consumed = src.len;
    if (written != count) {
        const next: usize = @as(u8, @truncate(control >> @as(u6, @intCast(8 * written))));
        consumed = if (next < width) next else next - overlap;
    }
    const low = @shuffle(T, values, undefined, [8]i32{ 0, 1, 2, 3, 4, 5, 6, 7 });
    x86.storeSelectedNonEmptyShort(T, dst[0..written], control, low);
    return .{ .consumed = consumed, .written = written };
}

pub inline fn filterShortRange(comptime T: type, src: []const T, dst: []T, comptime predicate: anytype) PackedFilterResult {
    return if (src.len >= 4) filterShortBytes(T, 4, src, dst, predicate) else filterShortBytes(T, 2, src, dst, predicate);
}

pub inline fn filterTiny(comptime T: type, src: []const T, dst: []T, comptime predicate: anytype) PackedFilterResult {
    if (src.len <= 1)
        return if (src.len == 0) .{ .consumed = 0, .written = 0 } else appendOneByte(T, src[0], dst, 0, 0, predicate);
    return filterShortRange(T, src, dst, predicate);
}

// Capacity ran out inside a mixed vector block (`bits != 0` and `dst.len - written < @popCount(bits)`).
// Uses scalar bit-scans for rem_cap <= 2 and 8-byte group permutation tables for rem_cap >= 3 (zero PDEP on E-cores).
pub noinline fn finishPartialMixedBlock(
    comptime T: type,
    comptime width: usize,
    src_block: [*]const T,
    dst: []T,
    consumed_in: usize,
    written_in: usize,
    bits: u32,
    values: @Vector(width, T),
) PackedFilterResult {
    var rem_cap = dst.len - written_in;
    if (rem_cap == 0) return .{ .consumed = consumed_in + ctzNonZero(bits), .written = written_in };
    if (rem_cap == 1) {
        const idx0 = ctzNonZero(bits);
        dst[written_in] = src_block[idx0];
        return .{ .consumed = consumed_in + ctzNonZero(bits & (bits - 1)), .written = written_in + 1 };
    }
    if (rem_cap == 2) {
        const idx0 = ctzNonZero(bits);
        dst[written_in] = src_block[idx0];
        const b1 = bits & (bits - 1);
        const idx1 = ctzNonZero(b1);
        dst[written_in + 1] = src_block[idx1];
        return .{ .consumed = consumed_in + ctzNonZero(b1 & (b1 - 1)), .written = written_in + 2 };
    }
    const perms = compact_bytes.permutations;
    var consumed = consumed_in;
    var written = written_in;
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

pub inline fn filterSub32Tail(
    comptime T: type,
    comptime lanes: usize,
    src: []const T,
    dst: []T,
    consumed_in: usize,
    written_in: usize,
    comptime predicate: anytype,
) PackedFilterResult {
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
                    if (tail.len == 0) return .{ .consumed = consumed, .written = dst.len };
                    x86.copyPartialBlock(T, 16, tail, src[consumed..]);
                    return .{ .consumed = consumed + tail.len, .written = dst.len };
                }
                dst[written..][0..16].* = values;
                written += 16;
                consumed += 16;
                if (comptime lanes > 16) break;
            } else if (bits != 0) {
                if (dst.len == written) return .{ .consumed = consumed + ctzNonZero(bits), .written = written };
                const count: usize = @popCount(bits);
                if (dst.len - written < count) {
                    @branchHint(.unlikely);
                    return finishPartialMixedBlock(T, 16, src.ptr + consumed, dst, consumed, written, bits, values);
                }
                x86.storeMixedBitsOutOfLine(T, 16, dst.ptr + written, bits, count, values);
                written += count;
                consumed += 16;
                if (comptime lanes > 16) break;
            } else {
                consumed += 16;
                if (comptime lanes > 16) {
                    if (consumed == src.len) return .{ .consumed = consumed, .written = written };
                    if (x86.maskBits(16, predicate(D, D.load(src[src.len - 16 ..])).lanes) == 0)
                        return .{ .consumed = src.len, .written = written };
                    break;
                }
            }
        }
        if (consumed == src.len) return .{ .consumed = consumed, .written = written };
    }

    const D8 = blocks.Block(T, .{ .fixed = 8 });
    const P = blocks.Block(T, .{ .fixed = 16 });
    while (src.len - consumed >= 8) {
        const values = D8.load(src[consumed..]);
        const bits = x86.maskBits(16, predicate(P, std.simd.repeat(16, values)).lanes) & 0xff;
        if (bits == 0xff) {
            if (dst.len - written < 8) {
                @branchHint(.unlikely);
                const tail = dst[written..];
                if (tail.len == 0) return .{ .consumed = consumed, .written = dst.len };
                x86.copyPartialBlock(T, 8, tail, src[consumed..]);
                return .{ .consumed = consumed + tail.len, .written = dst.len };
            }
            dst[written..][0..8].* = values;
            written += 8;
        } else if (bits != 0) {
            if (dst.len == written) return .{ .consumed = consumed + ctzNonZero(bits), .written = written };
            const count: usize = @popCount(bits);
            if (dst.len - written < count) {
                @branchHint(.unlikely);
                return finishPartialMixedBlock(T, 8, src.ptr + consumed, dst, consumed, written, bits, values);
            }
            x86.storeSelectedNonEmptyShort(T, dst[written..][0..count], compact_bytes.permutations[bits], values);
            written += count;
        }
        consumed += 8;
        if (comptime lanes > 8) break;
    }

    const remaining = src.len - consumed;
    if (remaining == 0) return .{ .consumed = consumed, .written = written };
    if (remaining == 1) return appendOneByte(T, src[consumed], dst, consumed, written, predicate);
    const tail = filterShortRange(T, src[consumed..], dst[written..], predicate);
    return .{ .consumed = consumed + tail.consumed, .written = written + tail.written };
}

// Precondition: src.len >= 256 and all bytes in src[0..verified_zero_end] (with verified_zero_end >= 64) are 0.
pub noinline fn scanEmptyAligned(
    comptime T: type,
    src: []const T,
    verified_zero_end: usize,
    comptime predicate: anytype,
) usize {
    if (verified_zero_end >= src.len) return src.len;
    const D = blocks.Block(T, .{ .fixed = 32 });
    const base = src.ptr;
    const end_ptr = base + src.len;
    var cur: [*]const T = @ptrFromInt((@intFromPtr(base) + verified_zero_end) & ~@as(usize, 63));
    while (@intFromPtr(end_ptr) - @intFromPtr(cur) >= 128) : (cur += 128) {
        const m0 = predicate(D, D.load(cur[0..32]));
        const m1 = predicate(D, D.load((cur + 32)[0..32]));
        const m2 = predicate(D, D.load((cur + 64)[0..32]));
        const m3 = predicate(D, D.load((cur + 96)[0..32]));
        if (x86.maskBits(32, m0.orWith(m1).orWith(m2.orWith(m3)).lanes) != 0) {
            @branchHint(.unlikely);
            const off = @intFromPtr(cur) - @intFromPtr(base);
            inline for (.{ m0, m1, m2, m3 }, 0..) |m, k| {
                const b = x86.maskBits(32, m.lanes);
                if (b != 0) return off + k * 32 + ctzNonZero(b);
            }
            unreachable;
        }
    }
    const rem = @intFromPtr(end_ptr) - @intFromPtr(cur);
    if (rem == 0) return src.len;
    if (rem <= 32) {
        const bl = x86.maskBits(32, predicate(D, D.load((end_ptr - 32)[0..32])).lanes);
        return if (bl != 0) (src.len - 32) + ctzNonZero(bl) else src.len;
    }
    const tail = end_ptr - 128;
    const m0 = predicate(D, D.load(tail[0..32]));
    const m1 = predicate(D, D.load((tail + 32)[0..32]));
    const m2 = predicate(D, D.load((tail + 64)[0..32]));
    const m3 = predicate(D, D.load((tail + 96)[0..32]));
    if (x86.maskBits(32, m0.orWith(m1).orWith(m2.orWith(m3)).lanes) != 0) {
        inline for (.{ m0, m1, m2, m3 }, 0..) |m, k| {
            const b = x86.maskBits(32, m.lanes);
            if (b != 0) return (src.len - 128) + k * 32 + ctzNonZero(b);
        }
        unreachable;
    }
    return src.len;
}

pub inline fn findFirstShort(comptime T: type, src: []const T, comptime predicate: anytype) usize {
    const D16 = blocks.Block(T, .{ .fixed = 16 });
    if (src.len >= 16) {
        const b0 = x86.maskBits(16, predicate(D16, D16.load(src)).lanes);
        if (b0 != 0) return ctzNonZero(b0);
        if (src.len == 16) return 16;
        const b1 = x86.maskBits(16, predicate(D16, D16.load(src[src.len - 16 ..])).lanes);
        return if (b1 != 0) (src.len - 16) + ctzNonZero(b1) else src.len;
    }
    inline for (.{ 8, 4, 2 }) |w| {
        if (src.len >= w) {
            const values = x86.loadPair(T, w, src[0..w], src[src.len - w ..][0..w]);
            var bits = x86.maskBits(16, predicate(D16, values).lanes);
            if (comptime w < 8) bits &= (@as(u32, 1) << (2 * w)) - 1;
            if (bits == 0) return src.len;
            const pos = ctzNonZero(bits);
            return if (pos < w) pos else (src.len - 2 * w) + pos;
        }
    }
    if (src.len == 1) {
        const D8 = blocks.Block(T, .{ .fixed = 8 });
        return if (predicate(D8, D8.splat(src[0])).lanes[0]) 0 else 1;
    }
    return 0;
}

pub noinline fn findFirst32(comptime T: type, sub: []const T, comptime predicate: anytype) usize {
    if (sub.len < 32) return findFirstShort(T, sub, predicate);
    const D = blocks.Block(T, .{ .fixed = 32 });
    const b0 = x86.maskBits(32, predicate(D, D.load(sub[0..])).lanes);
    if (b0 != 0) return ctzNonZero(b0);
    if (sub.len <= 64) {
        if (sub.len == 32) return 32;
        const b1 = x86.maskBits(32, predicate(D, D.load(sub[sub.len - 32 ..])).lanes);
        return if (b1 != 0) (sub.len - 32) + ctzNonZero(b1) else sub.len;
    }
    const b1 = x86.maskBits(32, predicate(D, D.load(sub[32..])).lanes);
    if (b1 != 0) return 32 + ctzNonZero(b1);
    if (sub.len >= 256) return scanEmptyAligned(T, sub, 64, predicate);
    var off: usize = 64;
    while (sub.len - off > 32) : (off += 32) {
        const b = x86.maskBits(32, predicate(D, D.load(sub[off..])).lanes);
        if (b != 0) return off + ctzNonZero(b);
    }
    const bl = x86.maskBits(32, predicate(D, D.load(sub[sub.len - 32 ..])).lanes);
    return if (bl != 0) (sub.len - 32) + ctzNonZero(bl) else sub.len;
}
