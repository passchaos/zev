const std = @import("std");
const builtin = @import("builtin");
const blocks = @import("../block.zig");

const has_avx2 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
    std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

const has_neon = builtin.cpu.arch == .aarch64 and builtin.cpu.arch.endian() == .little and
    builtin.zig_backend == .stage2_llvm and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);

const has_sse2 = (builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse2)) or has_neon;

const has_bmi = has_neon or (builtin.cpu.arch == .x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .bmi));

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    const bytes = lanes * @sizeOf(T);
    if (has_avx2 and bytes == 32) return true;
    if (!has_avx2 and has_sse2 and (bytes == 16 or (has_neon and bytes == 32))) return true;
    return false;
}

inline fn pmovmskb128(v: @Vector(16, u8)) u32 {
    return @extern(*const fn (@Vector(16, u8)) callconv(.c) u32, .{ .name = "llvm.x86.sse2.pmovmskb.128" })(v);
}

inline fn pmovmskb256(v: @Vector(32, u8)) u32 {
    return @extern(*const fn (@Vector(32, u8)) callconv(.c) u32, .{ .name = "llvm.x86.avx2.pmovmskb" })(v);
}

inline fn movmskps128(v: @Vector(4, f32)) u32 {
    return @extern(*const fn (@Vector(4, f32)) callconv(.c) u32, .{ .name = "llvm.x86.sse.movmsk.ps" })(v);
}

inline fn movmskps256(v: @Vector(8, f32)) u32 {
    return @extern(*const fn (@Vector(8, f32)) callconv(.c) u32, .{ .name = "llvm.x86.avx.movmsk.ps.256" })(v);
}

inline fn movmskpd128(v: @Vector(2, f64)) u32 {
    return @extern(*const fn (@Vector(2, f64)) callconv(.c) u32, .{ .name = "llvm.x86.sse2.movmsk.pd" })(v);
}

inline fn movmskpd256(v: @Vector(4, f64)) u32 {
    return @extern(*const fn (@Vector(4, f64)) callconv(.c) u32, .{ .name = "llvm.x86.avx.movmsk.pd.256" })(v);
}

inline fn shrn4(v: @Vector(8, u16)) @Vector(8, u8) {
    return @truncate(v >> @splat(4));
}

inline fn maskBits(comptime T: type, comptime lanes: usize, selected: @Vector(lanes, bool)) if (has_neon) u64 else u32 {
    const ElemBits = @Int(.unsigned, @bitSizeOf(T));
    const all1: ElemBits = std.math.maxInt(ElemBits);
    const raw = @select(ElemBits, selected, @as(@Vector(lanes, ElemBits), @splat(all1)), @as(@Vector(lanes, ElemBits), @splat(0)));
    if (comptime has_neon) {
        return @bitCast(shrn4(@bitCast(raw)));
    }
    const bytes = lanes * @sizeOf(T);
    return switch (@sizeOf(T)) {
        1, 2 => if (bytes == 32) pmovmskb256(@bitCast(raw)) else pmovmskb128(@bitCast(raw)),
        4 => if (bytes == 32) movmskps256(@bitCast(raw)) else movmskps128(@bitCast(raw)),
        8 => if (bytes == 32) movmskpd256(@bitCast(raw)) else movmskpd128(@bitCast(raw)),
        else => unreachable,
    };
}

inline fn laneShift(comptime T: type) comptime_int {
    if (has_neon) {
        return switch (@sizeOf(T)) {
            1 => 2,
            2 => 3,
            4 => 4,
            8 => 5,
            else => unreachable,
        };
    }
    return if (@sizeOf(T) == 2) 1 else 0;
}

inline fn ctzNonZero(bits: if (has_neon) u64 else u32) usize {
    if (comptime has_bmi) return @as(usize, @ctz(bits));
    // Emit plain x86-64 BSF instead of LLVM's `rep bsf` (decoded as BMI1 tzcnt).
    return asm ("bsfl %[bits], %[idx]"
        : [idx] "=r" (-> u32),
        : [bits] "r" (bits),
    );
}

inline fn firstLane(comptime T: type, bits: if (has_neon) u64 else u32) usize {
    if (bits == 0) unreachable;
    return ctzNonZero(bits) >> laneShift(T);
}

// Repeat two in-bounds slices so every lane in the 16-byte vector holds a real input element.
inline fn loadPair16(comptime T: type, comptime elems: usize, first: *const [elems]T, second: *const [elems]T) @Vector(16 / @sizeOf(T), T) {
    const byte_w = elems * @sizeOf(T);
    const Word = @Int(.unsigned, 8 * byte_w);
    const words: @Vector(2, Word) = .{ @bitCast(first.*), @bitCast(second.*) };
    return @bitCast(std.simd.repeat(16 / byte_w, words));
}

inline fn findShortPairIdx(comptime T: type, comptime byte_w: usize, src: []const T, comptime predicate: anytype) usize {
    const elems = byte_w / @sizeOf(T);
    const Half = blocks.Block(T, .{ .fixed = 16 / @sizeOf(T) });
    const values = loadPair16(T, elems, src[0..elems], src[src.len - elems ..][0..elems]);
    var bits = maskBits(T, Half.N, predicate(Half, values).lanes);
    if (comptime byte_w == 4) {
        const keep_bits = if (has_neon) 32 else 2 * elems * (if (@sizeOf(T) == 2) 2 else 1);
        bits &= (@as(@TypeOf(bits), 1) << keep_bits) - 1;
    }
    if (bits == 0) return src.len;
    const pos = firstLane(T, bits);
    if (pos < elems) return pos;
    return (src.len - elems) + (pos - elems);
}

// Out-of-line cold match resolver for the 4-vector unrolled loop so LLVM folds
// all four vector loads into the predicate comparisons inside the hot loop.
noinline fn resolve4(comptime T: type, comptime vec_bytes: usize, base: [*]const T, cur: [*]const T, comptime predicate: anytype) usize {
    const N = vec_bytes / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const off = (@intFromPtr(cur) - @intFromPtr(base)) / @sizeOf(T);
    inline for (0..3) |k| {
        const b = maskBits(T, N, predicate(D, D.load((cur + k * N)[0..N])).lanes);
        if (b != 0) return off + k * N + firstLane(T, b);
    }
    const b3 = maskBits(T, N, predicate(D, D.load((cur + 3 * N)[0..N])).lanes);
    return off + 3 * N + firstLane(T, b3);
}

inline fn findShortIdx(comptime T: type, comptime vec_bytes: usize, src: []const T, comptime predicate: anytype) usize {
    if (src.len == 0) return 0;
    const byte_len = src.len * @sizeOf(T);
    if (comptime vec_bytes == 32) {
        const Half = blocks.Block(T, .{ .fixed = 16 / @sizeOf(T) });
        if (byte_len >= 16) {
            const b0 = maskBits(T, Half.N, predicate(Half, Half.load(src)).lanes);
            if (b0 != 0) return firstLane(T, b0);
            if (src.len == Half.N) return src.len;
            const tail_off = src.len - Half.N;
            const b1 = maskBits(T, Half.N, predicate(Half, Half.load(src[tail_off..])).lanes);
            if (b1 != 0) return tail_off + firstLane(T, b1);
            return src.len;
        }
    }
    if (comptime @sizeOf(T) <= 4) {
        if (byte_len >= 8) return findShortPairIdx(T, 8, src, predicate);
    }
    if (comptime @sizeOf(T) <= 2) {
        if (byte_len >= 4) return findShortPairIdx(T, 4, src, predicate);
    }
    const S = blocks.Block(T, .{ .fixed = 1 });
    if (predicate(S, S.splat(src[0])).any()) return 0;
    if (comptime @sizeOf(T) == 1) {
        if (src.len > 1 and predicate(S, S.splat(src[1])).any()) return 1;
        if (src.len > 2 and predicate(S, S.splat(src[2])).any()) return 2;
    }
    return src.len;
}

inline fn findFirstWidthIdx(comptime T: type, comptime vec_bytes: usize, src: []const T, comptime predicate: anytype) usize {
    const N = vec_bytes / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });

    if (src.len < N) return findShortIdx(T, vec_bytes, src, predicate);

    // Check the first full vector immediately so early hits pay a single length branch.
    const b0 = maskBits(T, N, predicate(D, D.load(src)).lanes);
    if (b0 != 0) return firstLane(T, b0);
    if (src.len <= 2 * N) {
        if (src.len == N) return src.len;
        const last_off = src.len - N;
        const b1 = maskBits(T, N, predicate(D, D.load(src[last_off..])).lanes);
        if (b1 != 0) return last_off + firstLane(T, b1);
        return src.len;
    }

    // Check the second full vector so advancing to the next 2*vec_bytes boundary leaves no gap.
    const b1 = maskBits(T, N, predicate(D, D.load(src[N..])).lanes);
    if (b1 != 0) return N + firstLane(T, b1);
    if (src.len <= 4 * N) {
        if (src.len > 3 * N) {
            const b2 = maskBits(T, N, predicate(D, D.load(src[2 * N ..])).lanes);
            if (b2 != 0) return 2 * N + firstLane(T, b2);
        }
        const last_off = src.len - N;
        const bl = maskBits(T, N, predicate(D, D.load(src[last_off..])).lanes);
        if (bl != 0) return last_off + firstLane(T, bl);
        return src.len;
    }

    return findFirstLong(T, vec_bytes, src, predicate);
}

inline fn findFirstLong(comptime T: type, comptime vec_bytes: usize, src: []const T, comptime predicate: anytype) usize {
    const N = vec_bytes / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    // Align to 2*vec_bytes (64B cache line on AVX2, 32B on SSE2); checked prefix covers 1..2*N elements.
    const align_bytes = 2 * vec_bytes;
    const base = src.ptr;
    const end_ptr = base + src.len;
    const lead_bytes = align_bytes - (@intFromPtr(base) & (align_bytes - 1));
    var cur = base + (lead_bytes / @sizeOf(T));
    const step = 4 * N;

    if (@intFromPtr(end_ptr) - @intFromPtr(cur) >= step * @sizeOf(T)) {
        const loop_limit = end_ptr - step;
        while (@intFromPtr(cur) <= @intFromPtr(loop_limit)) : (cur += step) {
            const m0 = predicate(D, D.load(cur[0..N])).lanes;
            const m1 = predicate(D, D.load((cur + N)[0..N])).lanes;
            const m2 = predicate(D, D.load((cur + 2 * N)[0..N])).lanes;
            const m3 = predicate(D, D.load((cur + 3 * N)[0..N])).lanes;
            if (maskBits(T, N, (m0 | m1) | (m2 | m3)) != 0) {
                @branchHint(.unlikely);
                return resolve4(T, vec_bytes, base, cur, predicate);
            }
        }
    }

    // Clean bounded tail (at most 3 full vectors + 1 overlapping final vector, strictly in-bounds).
    while (@intFromPtr(end_ptr) - @intFromPtr(cur) > vec_bytes) : (cur += N) {
        const bt = maskBits(T, N, predicate(D, D.load(cur[0..N])).lanes);
        if (bt != 0) return (@intFromPtr(cur) - @intFromPtr(base)) / @sizeOf(T) + firstLane(T, bt);
    }
    if (@intFromPtr(cur) < @intFromPtr(end_ptr)) {
        const last_ptr = end_ptr - N;
        const bl = maskBits(T, N, predicate(D, D.load(last_ptr[0..N])).lanes);
        if (bl != 0) return (src.len - N) + firstLane(T, bl);
    }
    return src.len;
}

// Pass (ptr, len) as two scalar arguments so Zig lowers calls as pure tail calls with zero stack frame.
noinline fn findFirstShortNeon(comptime T: type, ptr: [*]const T, len: usize, comptime predicate: anytype) usize {
    return findShortIdx(T, 16, ptr[0..len], predicate);
}

noinline fn findFirstLongNeon(comptime T: type, ptr: [*]const T, len: usize, comptime predicate: anytype) usize {
    const src = ptr[0..len];
    const N = 16 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    const b0 = maskBits(T, N, predicate(D, D.load(src)).lanes);
    if (b0 != 0) return firstLane(T, b0);
    const b1 = maskBits(T, N, predicate(D, D.load(src[N..])).lanes);
    if (b1 != 0) return N + firstLane(T, b1);
    return findFirstLong(T, 16, src, predicate);
}

inline fn findFirstNeonIdx(comptime T: type, src: []const T, comptime predicate: anytype) usize {
    const N = 16 / @sizeOf(T);
    const D = blocks.Block(T, .{ .fixed = N });
    if (src.len > 4 * N) {
        @branchHint(.unlikely);
        return findFirstLongNeon(T, src.ptr, src.len, predicate);
    }
    if (src.len > 2 * N) {
        const last_off = src.len - N;
        if (src.len > 3 * N) {
            const m0 = predicate(D, D.load(src)).lanes;
            const m1 = predicate(D, D.load(src[N..])).lanes;
            const m2 = predicate(D, D.load(src[2 * N ..])).lanes;
            const ml = predicate(D, D.load(src[last_off..])).lanes;
            const b012 = maskBits(T, N, (m0 | m1) | m2);
            const bl = maskBits(T, N, ml);
            if (b012 != 0) {
                @branchHint(.unlikely);
                const b0 = maskBits(T, N, m0);
                if (b0 != 0) return firstLane(T, b0);
                const b1 = maskBits(T, N, m1);
                if (b1 != 0) return N + firstLane(T, b1);
                return 2 * N + firstLane(T, maskBits(T, N, m2));
            }
            if (bl != 0) return last_off + firstLane(T, bl);
            return src.len;
        }
        const m0 = predicate(D, D.load(src)).lanes;
        const m1 = predicate(D, D.load(src[N..])).lanes;
        const ml = predicate(D, D.load(src[last_off..])).lanes;
        const b01 = maskBits(T, N, m0 | m1);
        const bl = maskBits(T, N, ml);
        if (b01 != 0) {
            @branchHint(.unlikely);
            const b0 = maskBits(T, N, m0);
            if (b0 != 0) return firstLane(T, b0);
            return N + firstLane(T, maskBits(T, N, m1));
        }
        if (bl != 0) return last_off + firstLane(T, bl);
        return src.len;
    }
    if (src.len > N) {
        const last_off = src.len - N;
        const b0 = maskBits(T, N, predicate(D, D.load(src)).lanes);
        const bl = maskBits(T, N, predicate(D, D.load(src[last_off..])).lanes);
        if (b0 != 0) {
            @branchHint(.unlikely);
            return firstLane(T, b0);
        }
        if (bl != 0) return last_off + firstLane(T, bl);
        return src.len;
    }
    if (src.len < N) {
        @branchHint(.unlikely);
        return findFirstShortNeon(T, src.ptr, src.len, predicate);
    }
    const b0 = maskBits(T, N, predicate(D, D.load(src)).lanes);
    if (b0 != 0) return firstLane(T, b0);
    return src.len;
}

pub inline fn findFirst(comptime T: type, src: []const T, comptime predicate: anytype) ?usize {
    const idx = if (comptime has_neon)
        findFirstNeonIdx(T, src, predicate)
    else if (comptime has_avx2)
        findFirstWidthIdx(T, 32, src, predicate)
    else
        findFirstWidthIdx(T, 16, src, predicate);
    return if (idx == src.len) null else idx;
}
