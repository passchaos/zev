//! Sub-16-byte lane-replicating load/store primitives and short `< N` x86-64
//! handlers for `z.map` and `z.zip`.
const blocks = @import("../block.zig");

pub inline fn loadVec(comptime D: type, ptr: [*]const D.T, comptime offset: usize) D.V {
    return (ptr + offset)[0..D.N].*;
}

pub inline fn storeVec(comptime D: type, ptr: [*]D.T, comptime offset: usize, value: D.V) void {
    (ptr + offset)[0..D.N].* = value;
}

inline fn loadWord(comptime Word: type, comptime T: type, ptr: [*]const T, offset: usize) Word {
    const p: *align(1) const Word = @ptrCast(ptr + offset);
    return p.*;
}

inline fn storeWord(comptime Word: type, comptime T: type, ptr: [*]T, offset: usize, value: Word) void {
    const p: *align(1) Word = @ptrCast(ptr + offset);
    p.* = value;
}

// Matched non-overlapping loads & stores eliminate store-to-load forwarding stalls
// for both in-place transforms and immediate downstream consumers, while populating
// every lane of the 16-byte XMM vector with real in-bounds input elements.

inline fn loadSub16_8(comptime Half: type, ptr: [*]const Half.T, len: usize) Half.V {
    const T = Half.T;
    const lo = loadWord(u64, T, ptr, 0);
    if (comptime @sizeOf(T) == 4) {
        const hi: u64 = if (len == 3) blk: {
            const e2 = loadWord(u32, T, ptr, 2);
            break :blk @as(u64, e2) | (@as(u64, e2) << 32);
        } else lo;
        return @bitCast(@as(@Vector(2, u64), .{ lo, hi }));
    }
    if (comptime @sizeOf(T) == 2) {
        var hi: u64 = lo;
        if (len > 4) {
            if (len >= 6) {
                const w45 = loadWord(u32, T, ptr, 4);
                const w67: u32 = if (len == 7) blk: {
                    const w6 = loadWord(u16, T, ptr, 6);
                    break :blk @as(u32, w6) | (@as(u32, w6) << 16);
                } else w45;
                hi = @as(u64, w45) | (@as(u64, w67) << 32);
            } else {
                const w4 = loadWord(u16, T, ptr, 4);
                const p: u32 = @as(u32, w4) | (@as(u32, w4) << 16);
                hi = @as(u64, p) | (@as(u64, p) << 32);
            }
        }
        return @bitCast(@as(@Vector(2, u64), .{ lo, hi }));
    }
    const rem = len - 8;
    var hi: u64 = lo;
    if (rem != 0) {
        var tail: u64 = 0;
        var off: usize = 8;
        if (rem & 4 != 0) {
            tail = loadWord(u32, T, ptr, 8);
            off = 12;
        }
        if (rem & 2 != 0) {
            const w: u64 = loadWord(u16, T, ptr, off);
            tail |= if (rem & 4 != 0) w << 32 else w;
            off += 2;
        }
        if (rem & 1 != 0) {
            const sh: u6 = @intCast((rem - 1) * 8);
            tail |= @as(u64, loadWord(u8, T, ptr, off)) << sh;
        }
        const used_bits: u6 = @intCast(rem * 8);
        const used_mask = (@as(u64, 1) << used_bits) - 1;
        hi = tail | (lo & ~used_mask);
    }
    return @bitCast(@as(@Vector(2, u64), .{ lo, hi }));
}

inline fn storeSub16_8(comptime Half: type, dst: [*]Half.T, len: usize, value: Half.V) void {
    const T = Half.T;
    const out64: @Vector(2, u64) = @bitCast(value);
    storeWord(u64, T, dst, 0, out64[0]);
    if (comptime @sizeOf(T) == 4) {
        if (len == 3) {
            const out32: @Vector(4, u32) = @bitCast(value);
            storeWord(u32, T, dst, 2, out32[2]);
        }
        return;
    }
    if (comptime @sizeOf(T) == 2) {
        if (len > 4) {
            const hi = out64[1];
            if (len >= 6) {
                storeWord(u32, T, dst, 4, @truncate(hi));
                if (len == 7) storeWord(u16, T, dst, 6, @truncate(hi >> 32));
            } else {
                storeWord(u16, T, dst, 4, @truncate(hi));
            }
        }
        return;
    }
    const rem = len - 8;
    if (rem == 0) return;
    var tail: u64 = out64[1];
    var off: usize = 8;
    if (rem & 4 != 0) {
        storeWord(u32, T, dst, off, @truncate(tail));
        tail >>= 32;
        off += 4;
    }
    if (rem & 2 != 0) {
        storeWord(u16, T, dst, off, @truncate(tail));
        tail >>= 16;
        off += 2;
    }
    if (rem & 1 != 0) {
        storeWord(u8, T, dst, off, @truncate(tail));
    }
}

inline fn loadSub16_4(comptime Half: type, ptr: [*]const Half.T, len: usize) Half.V {
    const T = Half.T;
    const lo = loadWord(u32, T, ptr, 0);
    if (comptime @sizeOf(T) == 2) {
        const hi: u32 = if (len == 3) blk: {
            const e2 = loadWord(u16, T, ptr, 2);
            break :blk @as(u32, e2) | (@as(u32, e2) << 16);
        } else lo;
        return @bitCast(@as(@Vector(4, u32), .{ lo, hi, lo, hi }));
    }
    var hi: u32 = lo;
    if (len > 4) {
        if (len >= 6) {
            const b45 = loadWord(u16, T, ptr, 4);
            const b67: u16 = if (len == 7) blk: {
                const b6 = loadWord(u8, T, ptr, 6);
                break :blk @as(u16, b6) | (@as(u16, b6) << 8);
            } else b45;
            hi = @as(u32, b45) | (@as(u32, b67) << 16);
        } else {
            const b4 = loadWord(u8, T, ptr, 4);
            hi = @as(u32, b4) * 0x0101_0101;
        }
    }
    return @bitCast(@as(@Vector(4, u32), .{ lo, hi, lo, hi }));
}

inline fn storeSub16_4(comptime Half: type, dst: [*]Half.T, len: usize, value: Half.V) void {
    const T = Half.T;
    const out32: @Vector(4, u32) = @bitCast(value);
    storeWord(u32, T, dst, 0, out32[0]);
    if (comptime @sizeOf(T) == 2) {
        if (len == 3) storeWord(u16, T, dst, 2, @truncate(out32[1]));
        return;
    }
    if (len > 4) {
        const hi = out32[1];
        if (len >= 6) {
            storeWord(u16, T, dst, 4, @truncate(hi));
            if (len == 7) storeWord(u8, T, dst, 6, @truncate(hi >> 16));
        } else {
            storeWord(u8, T, dst, 4, @truncate(hi));
        }
    }
}

inline fn loadSub16_2(comptime Half: type, ptr: [*]const Half.T, len: usize) Half.V {
    const T = Half.T;
    const lo = loadWord(u16, T, ptr, 0);
    const hi: u16 = if (len == 3) blk: {
        const b2 = loadWord(u8, T, ptr, 2);
        break :blk @as(u16, b2) | (@as(u16, b2) << 8);
    } else lo;
    const pair: u32 = @as(u32, lo) | (@as(u32, hi) << 16);
    return @bitCast(@as(@Vector(4, u32), @splat(pair)));
}

inline fn storeSub16_2(comptime Half: type, dst: [*]Half.T, len: usize, value: Half.V) void {
    const out: u32 = @as(@Vector(4, u32), @bitCast(value))[0];
    storeWord(u16, Half.T, dst, 0, @truncate(out));
    if (len == 3) storeWord(u8, Half.T, dst, 2, @truncate(out >> 16));
}

pub noinline fn mapShort(
    comptime T: type,
    comptime vec_bytes: usize,
    src: [*]const T,
    dst: [*]T,
    len: usize,
    comptime transform: anytype,
) void {
    if (len == 0) return;
    const S = blocks.Block(T, .{ .fixed = 1 });
    if (len == 1) {
        dst[0] = transform(S, S.splat(src[0]))[0];
        return;
    }
    const Half = blocks.Block(T, .{ .fixed = 16 / @sizeOf(T) });
    if (comptime vec_bytes == 32) {
        if (len >= Half.N) {
            const r0 = transform(Half, loadVec(Half, src, 0));
            if (len == Half.N) {
                storeVec(Half, dst, 0, r0);
                return;
            }
            if (len == Half.N + 1) {
                storeVec(Half, dst, 0, r0);
                dst[Half.N] = transform(S, S.splat(src[Half.N]))[0];
                return;
            }
            if (comptime @sizeOf(T) == 4) {
                const tail_len = len - 4;
                const r1 = transform(Half, loadSub16_8(Half, src + 4, tail_len));
                storeVec(Half, dst, 0, r0);
                storeSub16_8(Half, dst + 4, tail_len, r1);
                return;
            }
            const last = len - Half.N;
            const r1 = transform(Half, loadVec(Half, src + last, 0));
            storeVec(Half, dst, 0, r0);
            storeVec(Half, dst + last, 0, r1);
            return;
        }
    }
    if (comptime @sizeOf(T) <= 4) {
        const elems8 = 8 / @sizeOf(T);
        if (comptime @sizeOf(T) == 4) {
            storeSub16_8(Half, dst, len, transform(Half, loadSub16_8(Half, src, len)));
            return;
        }
        if (len >= elems8) {
            storeSub16_8(Half, dst, len, transform(Half, loadSub16_8(Half, src, len)));
            return;
        }
    }
    if (comptime @sizeOf(T) <= 2) {
        const elems4 = 4 / @sizeOf(T);
        if (comptime @sizeOf(T) == 2) {
            storeSub16_4(Half, dst, len, transform(Half, loadSub16_4(Half, src, len)));
            return;
        }
        if (len >= elems4) {
            storeSub16_4(Half, dst, len, transform(Half, loadSub16_4(Half, src, len)));
            return;
        }
    }
    if (comptime @sizeOf(T) == 1) {
        storeSub16_2(Half, dst, len, transform(Half, loadSub16_2(Half, src, len)));
        return;
    }
    unreachable;
}

pub noinline fn zipShort(
    comptime T: type,
    comptime vec_bytes: usize,
    a: [*]const T,
    b: [*]const T,
    dst: [*]T,
    len: usize,
    comptime transform: anytype,
) void {
    if (len == 0) return;
    const S = blocks.Block(T, .{ .fixed = 1 });
    if (len == 1) {
        dst[0] = transform(S, S.splat(a[0]), S.splat(b[0]))[0];
        return;
    }
    const Half = blocks.Block(T, .{ .fixed = 16 / @sizeOf(T) });
    if (comptime vec_bytes == 32) {
        if (len >= Half.N) {
            const r0 = transform(Half, loadVec(Half, a, 0), loadVec(Half, b, 0));
            if (len == Half.N) {
                storeVec(Half, dst, 0, r0);
                return;
            }
            if (len == Half.N + 1) {
                storeVec(Half, dst, 0, r0);
                dst[Half.N] = transform(S, S.splat(a[Half.N]), S.splat(b[Half.N]))[0];
                return;
            }
            if (comptime @sizeOf(T) == 4) {
                const tail_len = len - 4;
                const r1 = transform(Half, loadSub16_8(Half, a + 4, tail_len), loadSub16_8(Half, b + 4, tail_len));
                storeVec(Half, dst, 0, r0);
                storeSub16_8(Half, dst + 4, tail_len, r1);
                return;
            }
            const last = len - Half.N;
            const r1 = transform(Half, loadVec(Half, a + last, 0), loadVec(Half, b + last, 0));
            storeVec(Half, dst, 0, r0);
            storeVec(Half, dst + last, 0, r1);
            return;
        }
    }
    if (comptime @sizeOf(T) <= 4) {
        const elems8 = 8 / @sizeOf(T);
        if (comptime @sizeOf(T) == 4) {
            storeSub16_8(Half, dst, len, transform(Half, loadSub16_8(Half, a, len), loadSub16_8(Half, b, len)));
            return;
        }
        if (len >= elems8) {
            storeSub16_8(Half, dst, len, transform(Half, loadSub16_8(Half, a, len), loadSub16_8(Half, b, len)));
            return;
        }
    }
    if (comptime @sizeOf(T) <= 2) {
        const elems4 = 4 / @sizeOf(T);
        if (comptime @sizeOf(T) == 2) {
            storeSub16_4(Half, dst, len, transform(Half, loadSub16_4(Half, a, len), loadSub16_4(Half, b, len)));
            return;
        }
        if (len >= elems4) {
            storeSub16_4(Half, dst, len, transform(Half, loadSub16_4(Half, a, len), loadSub16_4(Half, b, len)));
            return;
        }
    }
    if (comptime @sizeOf(T) == 1) {
        storeSub16_2(Half, dst, len, transform(Half, loadSub16_2(Half, a, len), loadSub16_2(Half, b, len)));
        return;
    }
    unreachable;
}
