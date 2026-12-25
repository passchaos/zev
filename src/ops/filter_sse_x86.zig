const std = @import("std");
const builtin = @import("builtin");
const blocks = @import("../block.zig");
const avx2 = @import("../intrinsics/x86_avx2.zig");
const compact_bytes = @import("compact_bytes.zig");
const compact_x86 = @import("compact_x86.zig");
const compact_word = @import("compact_word_x86.zig");
const compact_wide = @import("compact_wide_x86.zig");
const compact_sse = @import("compact_sse_x86.zig");

const Bytes16 = @Vector(16, u8);
const has_bmi = std.Target.x86.featureSetHas(builtin.cpu.features, .bmi);

// LLVM lowers the packed pair as two scalar registers without stack struct temporaries.
pub const PackedFilterResult = packed struct { consumed: usize, written: usize };

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    return lanes == 16 / @sizeOf(T) and compact_sse.supported(T, lanes);
}

fn BatchMask(comptime T: type) type {
    return if (@sizeOf(T) == 1) u64 else u32;
}

inline fn ctzNonZero(bits: u32) usize {
    if (comptime has_bmi) return @as(usize, @ctz(bits));
    // Plain x86-64 BSF avoids LLVM emitting `rep bsf` (decoded as BMI1 tzcnt).
    return asm ("bsfl %[bits], %[idx]"
        : [idx] "=r" (-> u32),
        : [bits] "r" (bits),
    );
}

inline fn pmovmskb128(v: Bytes16) u32 {
    return @extern(*const fn (Bytes16) callconv(.c) u32, .{ .name = "llvm.x86.sse2.pmovmskb.128" })(v);
}

inline fn packsswb128(a: @Vector(8, i16), b: @Vector(8, i16)) @Vector(16, i8) {
    return @extern(*const fn (@Vector(8, i16), @Vector(8, i16)) callconv(.c) @Vector(16, i8), .{ .name = "llvm.x86.sse2.packsswb.128" })(a, b);
}

inline fn movmskps128(v: @Vector(4, f32)) u32 {
    return @extern(*const fn (@Vector(4, f32)) callconv(.c) u32, .{ .name = "llvm.x86.sse.movmsk.ps" })(v);
}

inline fn movmskpd128(v: @Vector(2, f64)) u32 {
    return @extern(*const fn (@Vector(2, f64)) callconv(.c) u32, .{ .name = "llvm.x86.sse2.movmsk.pd" })(v);
}

inline fn maskBits16(comptime T: type, selected: @Vector(16 / @sizeOf(T), bool)) u32 {
    return switch (@sizeOf(T)) {
        1 => compact_sse.scalarBits(u32, pmovmskb128(@select(u8, selected, @as(Bytes16, @splat(0xff)), @as(Bytes16, @splat(0))))),
        2 => blk: {
            const raw = @select(i16, selected, @as(@Vector(8, i16), @splat(-1)), @as(@Vector(8, i16), @splat(0)));
            break :blk compact_sse.scalarBits(u32, pmovmskb128(@bitCast(packsswb128(raw, @splat(0)))));
        },
        4 => compact_sse.scalarBits(u32, movmskps128(@bitCast(@select(u32, selected, @as(@Vector(4, u32), @splat(~@as(u32, 0))), @as(@Vector(4, u32), @splat(0)))))),
        8 => compact_sse.scalarBits(u32, movmskpd128(@bitCast(@select(u64, selected, @as(@Vector(2, u64), @splat(~@as(u64, 0))), @as(@Vector(2, u64), @splat(0)))))),
        else => unreachable,
    };
}

// Fast all-ones / all-zeros test mask (avoids packsswb for 16-bit by testing byte sign bits).
inline fn maskBytes16(comptime T: type, selected: @Vector(16 / @sizeOf(T), bool)) u32 {
    if (comptime @sizeOf(T) == 2) {
        const raw = @select(u16, selected, @as(@Vector(8, u16), @splat(0xffff)), @as(@Vector(8, u16), @splat(0)));
        return compact_sse.scalarBits(u32, pmovmskb128(@bitCast(raw)));
    }
    return maskBits16(T, selected);
}

inline fn allBytes16(comptime T: type) comptime_int {
    return switch (@sizeOf(T)) {
        1, 2 => 0xffff,
        4 => 0xf,
        8 => 0x3,
        else => unreachable,
    };
}

inline fn allBits16(comptime T: type) comptime_int {
    return (1 << (16 / @sizeOf(T))) - 1;
}

inline fn storeOverhang(comptime T: type) comptime_int {
    return if (@sizeOf(T) == 1) 8 else 16 / @sizeOf(T);
}

// Pack four 16-byte vector masks into one scalar register so batch popcount is a single POPCNT.
inline fn packBatchMasks(comptime T: type, m0: @Vector(16 / @sizeOf(T), bool), m1: @Vector(16 / @sizeOf(T), bool), m2: @Vector(16 / @sizeOf(T), bool), m3: @Vector(16 / @sizeOf(T), bool)) BatchMask(T) {
    if (comptime @sizeOf(T) == 2) {
        const s0 = @select(i16, m0, @as(@Vector(8, i16), @splat(-1)), @as(@Vector(8, i16), @splat(0)));
        const s1 = @select(i16, m1, @as(@Vector(8, i16), @splat(-1)), @as(@Vector(8, i16), @splat(0)));
        const s2 = @select(i16, m2, @as(@Vector(8, i16), @splat(-1)), @as(@Vector(8, i16), @splat(0)));
        const s3 = @select(i16, m3, @as(@Vector(8, i16), @splat(-1)), @as(@Vector(8, i16), @splat(0)));
        const p01: u32 = compact_sse.scalarBits(u32, pmovmskb128(@bitCast(packsswb128(s0, s1))));
        const p23: u32 = compact_sse.scalarBits(u32, pmovmskb128(@bitCast(packsswb128(s2, s3))));
        return p01 | (p23 << 16);
    }
    const M = BatchMask(T);
    const N = 16 / @sizeOf(T);
    return @as(M, maskBits16(T, m0)) | (@as(M, maskBits16(T, m1)) << N) | (@as(M, maskBits16(T, m2)) << (2 * N)) | (@as(M, maskBits16(T, m3)) << (3 * N));
}

inline fn storeVecUnmasked(comptime T: type, out_ptr: [*]T, value: @Vector(16 / @sizeOf(T), T), bits: u32) usize {
    if (comptime @sizeOf(T) == 1) {
        const lo_bits: u8 = @truncate(bits);
        const hi_bits: u8 = @truncate(bits >> 8);
        const control: Bytes16 = @bitCast(@Vector(2, u64){ compact_bytes.permutations[lo_bits], compact_x86.permutations_hi[hi_bits] });
        const grouped: @Vector(2, f64) = @bitCast(avx2.shuffleBytes128(@bitCast(value), control));
        const dst_b: [*]u8 = @ptrCast(out_ptr);
        @as(*align(1) f64, @ptrCast(dst_b)).* = grouped[0];
        @as(*align(1) f64, @ptrCast(dst_b + @popCount(lo_bits))).* = grouped[1];
        return @popCount(@as(u16, @truncate(bits)));
    }
    const N = 16 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const ctrl: Bytes16 = switch (@sizeOf(T)) {
        2 => compact_word.compress8_controls[@as(u8, @truncate(bits))],
        4 => compact_wide.dword4_shuf[@as(u4, @truncate(bits))],
        8 => compact_wide.qword2_compress_controls[@as(u2, @truncate(bits))],
        else => unreachable,
    };
    D.store(out_ptr[0..N], @bitCast(avx2.shuffleBytes128(@bitCast(value), ctrl)));
    return @popCount(bits);
}

// Writes all kept elements of a 4-vector batch with overhang strictly < storeOverhang(T).
inline fn storeBatchUnmasked(comptime T: type, out_ptr: [*]T, v0: @Vector(16 / @sizeOf(T), T), v1: @Vector(16 / @sizeOf(T), T), v2: @Vector(16 / @sizeOf(T), T), v3: @Vector(16 / @sizeOf(T), T), packed_masks: BatchMask(T)) void {
    const N = 16 / @sizeOf(T);
    const mask_unit: BatchMask(T) = (1 << N) - 1;
    var pos: usize = 0;
    pos += storeVecUnmasked(T, out_ptr + pos, v0, @truncate(packed_masks & mask_unit));
    pos += storeVecUnmasked(T, out_ptr + pos, v1, @truncate((packed_masks >> N) & mask_unit));
    pos += storeVecUnmasked(T, out_ptr + pos, v2, @truncate((packed_masks >> (2 * N)) & mask_unit));
    _ = storeVecUnmasked(T, out_ptr + pos, v3, @truncate((packed_masks >> (3 * N)) & mask_unit));
}

// Exact copy of 1..64 bytes with zero loop and zero memcpy call.
inline fn copyExactUpTo64(comptime T: type, dst: [*]T, src: [*]const T, n: usize) void {
    if (n == 0) return;
    const byte_n = n * @sizeOf(T);
    const d: [*]u8 = @ptrCast(dst);
    const s: [*]const u8 = @ptrCast(src);
    if (byte_n >= 32) {
        const last = byte_n - 32;
        @as(*align(1) Bytes16, @ptrCast(d)).* = @as(*align(1) const Bytes16, @ptrCast(s)).*;
        @as(*align(1) Bytes16, @ptrCast(d + 16)).* = @as(*align(1) const Bytes16, @ptrCast(s + 16)).*;
        @as(*align(1) Bytes16, @ptrCast(d + last)).* = @as(*align(1) const Bytes16, @ptrCast(s + last)).*;
        @as(*align(1) Bytes16, @ptrCast(d + last + 16)).* = @as(*align(1) const Bytes16, @ptrCast(s + last + 16)).*;
        return;
    }
    if (byte_n >= 16) {
        const last = byte_n - 16;
        @as(*align(1) Bytes16, @ptrCast(d)).* = @as(*align(1) const Bytes16, @ptrCast(s)).*;
        @as(*align(1) Bytes16, @ptrCast(d + last)).* = @as(*align(1) const Bytes16, @ptrCast(s + last)).*;
        return;
    }
    if (byte_n >= 8) {
        @as(*align(1) u64, @ptrCast(d)).* = @as(*align(1) const u64, @ptrCast(s)).*;
        @as(*align(1) u64, @ptrCast(d + (byte_n - 8))).* = @as(*align(1) const u64, @ptrCast(s + (byte_n - 8))).*;
        return;
    }
    if (comptime @sizeOf(T) <= 4) if (byte_n >= 4) {
        @as(*align(1) u32, @ptrCast(d)).* = @as(*align(1) const u32, @ptrCast(s)).*;
        @as(*align(1) u32, @ptrCast(d + (byte_n - 4))).* = @as(*align(1) const u32, @ptrCast(s + (byte_n - 4))).*;
        return;
    };
    if (comptime @sizeOf(T) <= 2) if (byte_n >= 2) {
        @as(*align(1) u16, @ptrCast(d)).* = @as(*align(1) const u16, @ptrCast(s)).*;
        @as(*align(1) u16, @ptrCast(d + (byte_n - 2))).* = @as(*align(1) const u16, @ptrCast(s + (byte_n - 2))).*;
        return;
    };
    if (comptime @sizeOf(T) == 1) d[0] = s[0];
}

// Exact copy of arbitrary n elements (used for <= 320B stage flushes) without memcpy call.
inline fn copyExactStage(comptime T: type, dst: [*]T, src: [*]const T, n: usize) void {
    if (n == 0) return;
    const byte_n = n * @sizeOf(T);
    if (byte_n <= 64) return copyExactUpTo64(T, dst, src, n);
    const d: [*]u8 = @ptrCast(dst);
    const s: [*]const u8 = @ptrCast(src);
    var off: usize = 0;
    while (off + 32 < byte_n) : (off += 32) {
        const a = @as(*align(1) const Bytes16, @ptrCast(s + off)).*;
        const b = @as(*align(1) const Bytes16, @ptrCast(s + off + 16)).*;
        @as(*align(1) Bytes16, @ptrCast(d + off)).* = a;
        @as(*align(1) Bytes16, @ptrCast(d + off + 16)).* = b;
        // Keep the 32B SSE2 copy inline instead of triggering a PLT memcpy call.
        off = asm (""
            : [out] "=r" (-> usize),
            : [in] "0" (off),
        );
    }
    const last = byte_n - 32;
    @as(*align(1) Bytes16, @ptrCast(d + last)).* = @as(*align(1) const Bytes16, @ptrCast(s + last)).*;
    @as(*align(1) Bytes16, @ptrCast(d + last + 16)).* = @as(*align(1) const Bytes16, @ptrCast(s + last + 16)).*;
}

noinline fn storeBatchExactCold(comptime T: type, dst_ptr: [*]T, v0: @Vector(16 / @sizeOf(T), T), v1: @Vector(16 / @sizeOf(T), T), v2: @Vector(16 / @sizeOf(T), T), v3: @Vector(16 / @sizeOf(T), T), packed_masks: BatchMask(T), total_count: usize) void {
    if (total_count == 0) return;
    const width = 4 * (16 / @sizeOf(T));
    var tmp: [width + storeOverhang(T)]T align(16) = undefined;
    storeBatchUnmasked(T, &tmp, v0, v1, v2, v3, packed_masks);
    copyExactUpTo64(T, dst_ptr, &tmp, total_count);
}

// Capacity ran out inside a single vector block whose lanes and bitmask are already known.
noinline fn finishPartialBlock(comptime T: type, dst: []T, consumed: usize, written_in: usize, bits_in: u32, values: @Vector(16 / @sizeOf(T), T)) PackedFilterResult {
    const N = 16 / @sizeOf(T);
    std.debug.assert(bits_in != 0 and dst.len - written_in < @popCount(bits_in));
    var written = written_in;
    var b = bits_in;
    const scalars: [N]T = values;
    while (b != 0) {
        const lane = ctzNonZero(b);
        if (written == dst.len) return .{ .consumed = consumed + lane, .written = written };
        dst[written] = scalars[lane];
        written += 1;
        b &= b - 1;
    }
    unreachable;
}

inline fn appendOne(comptime T: type, value: T, dst: []T, consumed: usize, written: usize, comptime predicate: anytype) PackedFilterResult {
    const S = blocks.Block(T, .{ .fixed = 1 });
    if (predicate(S, S.splat(value)).lanes[0]) {
        if (written < dst.len) {
            dst[written] = value;
            return .{ .consumed = consumed + 1, .written = written + 1 };
        }
        return .{ .consumed = consumed, .written = written };
    }
    return .{ .consumed = consumed + 1, .written = written };
}

// Load two exact in-bounds slices and repeat to fill 16 bytes so every lane is a real input element.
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
        copyExactUpTo64(T, dst.ptr + written_in, tail_src.ptr, n);
        return .{ .consumed = consumed + n, .written = written_in + n };
    }
    const overlap: u5 = @intCast(2 * width - rem);
    if (comptime width >= 4) {
        const physical: u32 = selected & (head_mask | ((tail_mask << overlap) & full_mask));
        const count: usize = @popCount(physical);
        if (dst.len - written_in >= count) {
            _ = compact_sse.store(T, N, dst[written_in..], values, @truncate(physical));
            return .{ .consumed = src.len, .written = written_in + count };
        }
    }
    var kept: u32 = (selected & head_mask) | ((selected >> overlap) & tail_mask);
    var written = written_in;
    while (kept != 0) {
        const idx = ctzNonZero(kept);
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
    if (rem == 1) return appendOne(T, src[consumed], dst, consumed, written, predicate);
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
        const m0 = predicate(D, D.load(src[offset..])).lanes;
        const m1 = predicate(D, D.load(src[offset + N ..])).lanes;
        const m2 = predicate(D, D.load(src[offset + 2 * N ..])).lanes;
        const m3 = predicate(D, D.load(src[offset + 3 * N ..])).lanes;
        if (maskBytes16(T, (m0 | m1) | (m2 | m3)) != 0) {
            const b0 = maskBits16(T, m0);
            if (b0 != 0) return .{ .consumed = offset + ctzNonZero(b0), .written = written };
            const b1 = maskBits16(T, m1);
            if (b1 != 0) return .{ .consumed = offset + N + ctzNonZero(b1), .written = written };
            const b2 = maskBits16(T, m2);
            if (b2 != 0) return .{ .consumed = offset + 2 * N + ctzNonZero(b2), .written = written };
            return .{ .consumed = offset + 3 * N + ctzNonZero(maskBits16(T, m3)), .written = written };
        }
    }
    while (src.len - offset >= N) : (offset += N) {
        const b = maskBits16(T, predicate(D, D.load(src[offset..])).lanes);
        if (b != 0) return .{ .consumed = offset + ctzNonZero(b), .written = written };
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
        const m0 = predicate(D, D.load(src[offset..])).lanes;
        const m1 = predicate(D, D.load(src[offset + N ..])).lanes;
        const m2 = predicate(D, D.load(src[offset + 2 * N ..])).lanes;
        const m3 = predicate(D, D.load(src[offset + 3 * N ..])).lanes;
        if (maskBytes16(T, (m0 | m1) | (m2 | m3)) != 0) return offset;
    }
    return offset;
}

noinline fn finishSingleBlocksCold(comptime T: type, src: []const T, dst: []T, consumed_in: usize, written_in: usize, comptime predicate: anytype) PackedFilterResult {
    const N = 16 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const all_bits = allBits16(T);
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
                copyExactUpTo64(T, dst.ptr + written, src.ptr + consumed, n);
                return .{ .consumed = consumed + n, .written = dst.len };
            }
            D.store(dst[written..], values);
            written += N;
        } else {
            const count: usize = @popCount(bits);
            if (dst.len - written < count) {
                @branchHint(.unlikely);
                return finishPartialBlock(T, dst, consumed, written, bits, values);
            }
            _ = compact_sse.store(T, N, dst[written..], values, @truncate(bits));
            written += count;
        }
    }
    return filterTail(T, src, dst, consumed, written, predicate);
}

// High-selectivity lookahead bulk engine: writes branchless unmasked stores directly
// into dst whenever the already-evaluated next batch guarantees >= storeOverhang(T)
// kept elements (and dst headroom fits both batches), preserving strict exact-prefix writes.
noinline fn filterBulkDense(comptime T: type, src: []const T, dst: []T, consumed_in: usize, written_in: usize, comptime predicate: anytype) PackedFilterResult {
    const N = 16 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const width = 4 * N;
    const overhang = storeOverhang(T);

    var src_cur = src.ptr + consumed_in;
    const src_limit = src.ptr + (src.len - 2 * width);
    var dst_cur = dst.ptr + written_in;
    const dst_end = dst.ptr + dst.len;
    const dst_safe = if (dst.len >= 2 * width) dst_end - 2 * width else dst.ptr;

    var cur_v0 = D.load(src_cur[0..N]);
    var cur_v1 = D.load((src_cur + N)[0..N]);
    var cur_v2 = D.load((src_cur + 2 * N)[0..N]);
    var cur_v3 = D.load((src_cur + 3 * N)[0..N]);
    var cur_masks = packBatchMasks(T, predicate(D, cur_v0).lanes, predicate(D, cur_v1).lanes, predicate(D, cur_v2).lanes, predicate(D, cur_v3).lanes);
    var cur_cnt: usize = @popCount(cur_masks);

    if (dst.len >= 2 * width) {
        while (@intFromPtr(src_cur) <= @intFromPtr(src_limit) and @intFromPtr(dst_cur) <= @intFromPtr(dst_safe)) {
            const nxt_ptr = src_cur + width;
            const nv0 = D.load(nxt_ptr[0..N]);
            const nv1 = D.load((nxt_ptr + N)[0..N]);
            const nv2 = D.load((nxt_ptr + 2 * N)[0..N]);
            const nv3 = D.load((nxt_ptr + 3 * N)[0..N]);
            const nxt_masks = packBatchMasks(T, predicate(D, nv0).lanes, predicate(D, nv1).lanes, predicate(D, nv2).lanes, predicate(D, nv3).lanes);
            const nxt_cnt: usize = @popCount(nxt_masks);

            if (nxt_cnt >= overhang) {
                storeBatchUnmasked(T, dst_cur, cur_v0, cur_v1, cur_v2, cur_v3, cur_masks);
                dst_cur += cur_cnt;
            } else if (cur_cnt != 0) {
                @branchHint(.unlikely);
                storeBatchExactCold(T, dst_cur, cur_v0, cur_v1, cur_v2, cur_v3, cur_masks, cur_cnt);
                dst_cur += cur_cnt;
            }

            cur_v0 = nv0;
            cur_v1 = nv1;
            cur_v2 = nv2;
            cur_v3 = nv3;
            cur_masks = nxt_masks;
            cur_cnt = nxt_cnt;
            src_cur = nxt_ptr;
        }
    }

    const rem_cap = (@intFromPtr(dst_end) - @intFromPtr(dst_cur)) / @sizeOf(T);
    if (cur_cnt <= rem_cap) {
        if (cur_cnt != 0) {
            storeBatchExactCold(T, dst_cur, cur_v0, cur_v1, cur_v2, cur_v3, cur_masks, cur_cnt);
            dst_cur += cur_cnt;
        }
        src_cur += width;
    }

    const c = (@intFromPtr(src_cur) - @intFromPtr(src.ptr)) / @sizeOf(T);
    const w = (@intFromPtr(dst_cur) - @intFromPtr(dst.ptr)) / @sizeOf(T);
    return finishSingleBlocksCold(T, src, dst, c, w, predicate);
}

// Low-selectivity bulk engine: branchless unmasked stores into a 4K-alias-guarded L1D
// staging buffer, flushed with exact copyExactStage.
noinline fn filterBulkSparse(comptime T: type, src: []const T, dst: []T, consumed_in: usize, written_in: usize, comptime predicate: anytype) PackedFilterResult {
    const N = 16 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const width = 4 * N;
    const overhang = storeOverhang(T);
    const stage_flush = 256 / @sizeOf(T);
    const stage_cap = stage_flush + width + overhang;
    const alias_shift = 1024 / @sizeOf(T);

    var stage_raw: [stage_cap + alias_shift]T align(16) = undefined;
    const ctrl0_addr: usize = switch (@sizeOf(T)) {
        1 => @intFromPtr(&compact_bytes.permutations[0]),
        2 => @intFromPtr(&compact_word.compress8_controls[0]),
        4 => @intFromPtr(&compact_wide.dword4_shuf[0]),
        8 => @intFromPtr(&compact_wide.qword2_compress_controls[0]),
        else => unreachable,
    };
    const page_dist = (@intFromPtr(&stage_raw) -% ctrl0_addr) & 0xfff;
    const stage_off: usize = if (page_dist < 512 or page_dist > 3584) alias_shift else 0;
    const stage: [*]T = @as([*]T, &stage_raw) + stage_off;

    var buf_len: usize = 0;
    var consumed = consumed_in;
    var written = written_in;

    while (src.len - consumed >= width) {
        if (buf_len >= stage_flush) {
            copyExactStage(T, dst.ptr + written, stage, buf_len);
            written += buf_len;
            buf_len = 0;
        }
        if (dst.len - written < buf_len + width) {
            @branchHint(.unlikely);
            if (buf_len != 0) {
                copyExactStage(T, dst.ptr + written, stage, buf_len);
                written += buf_len;
                buf_len = 0;
            }
            break;
        }
        const v0 = D.load(src[consumed..]);
        const v1 = D.load(src[consumed + N ..]);
        const v2 = D.load(src[consumed + 2 * N ..]);
        const v3 = D.load(src[consumed + 3 * N ..]);
        const masks = packBatchMasks(T, predicate(D, v0).lanes, predicate(D, v1).lanes, predicate(D, v2).lanes, predicate(D, v3).lanes);
        storeBatchUnmasked(T, stage + buf_len, v0, v1, v2, v3, masks);
        buf_len += @popCount(masks);
        consumed += width;
    }

    if (buf_len != 0) {
        copyExactStage(T, dst.ptr + written, stage, buf_len);
        written += buf_len;
    }
    return finishSingleBlocksCold(T, src, dst, consumed, written, predicate);
}

inline fn callBulkEngine(comptime T: type, src: []const T, dst: []T, consumed: usize, written: usize, batch_cnt: usize, comptime predicate: anytype) PackedFilterResult {
    if (batch_cnt < storeOverhang(T)) return filterBulkSparse(T, src, dst, consumed, written, predicate);
    return filterBulkDense(T, src, dst, consumed, written, predicate);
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
            if (b0 != 0) return .{ .consumed = ctzNonZero(b0), .written = 0 };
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
                const v0 = D.load(src[consumed..]);
                const v1 = D.load(src[consumed + N ..]);
                const v2 = D.load(src[consumed + 2 * N ..]);
                const v3 = D.load(src[consumed + 3 * N ..]);
                const m0 = predicate(D, v0).lanes;
                const m1 = predicate(D, v1).lanes;
                const m2 = predicate(D, v2).lanes;
                const m3 = predicate(D, v3).lanes;
                if (maskBytes16(T, (m0 & m1) & (m2 & m3)) != all_bytes) {
                    written = consumed;
                    if (maskBytes16(T, (m0 | m1) | (m2 | m3)) == 0) {
                        consumed = skipDroppedBatches(T, src, consumed + width, predicate);
                        if (consumed == src.len) return .{ .consumed = consumed, .written = written };
                        if (src.len - consumed >= 3 * width and dst.len - written >= 2 * width) {
                            const d0 = D.load(src[consumed..]);
                            const d1 = D.load(src[consumed + N ..]);
                            const d2 = D.load(src[consumed + 2 * N ..]);
                            const d3 = D.load(src[consumed + 3 * N ..]);
                            const dm = packBatchMasks(T, predicate(D, d0).lanes, predicate(D, d1).lanes, predicate(D, d2).lanes, predicate(D, d3).lanes);
                            const added: usize = @popCount(dm);
                            storeBatchExactCold(T, dst.ptr + written, d0, d1, d2, d3, dm, added);
                            return callBulkEngine(T, src, dst, consumed + width, written + added, added, predicate);
                        }
                        break;
                    }
                    const masks = packBatchMasks(T, m0, m1, m2, m3);
                    const added: usize = @popCount(masks);
                    storeBatchExactCold(T, dst.ptr + written, v0, v1, v2, v3, masks, added);
                    consumed += width;
                    written += added;
                    if (src.len - consumed >= 2 * width and dst.len - written >= 2 * width) {
                        return callBulkEngine(T, src, dst, consumed, written, added, predicate);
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
