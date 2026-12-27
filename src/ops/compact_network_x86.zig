//! Target-neutral compaction and expansion for every element type and lane
//! count Zev exposes, expressed only with constant permutations, per-lane
//! integer arithmetic, and selects.
//!
//! The stable rank of each lane is a prefix sum over the mask, so each lane
//! knows how far it must travel. A lane's travel distance is a small integer,
//! so it decomposes into one conditional move per set bit of that distance:
//! `log2(lanes)` vector steps, each a constant permutation plus a blend. LLVM
//! lowers the permutations to `pslldq`/`psrldq` on SSE2, `palignr` on SSSE3,
//! and `vpalignr`/`vperm2i128` on AVX2, so the same source is a vector path on
//! every x86_64 profile, including `baseline` which has no byte shuffle.
//!
//! Movement order matters and is not symmetric:
//!   * compaction moves lanes toward lower indices, so the steps run from the
//!     least significant travel bit upward;
//!   * expansion moves lanes toward higher indices, so the steps run from the
//!     most significant travel bit downward, and a lane that stepped aside
//!     must be cleared so a later step cannot copy a stale duplicate.
//!
//! This backend is deliberately the last one tried: it only runs for shapes the
//! table-driven SSSE3/AVX2 backends do not cover.

const std = @import("std");
const builtin = @import("builtin");

const is_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const is_aarch64 = builtin.cpu.arch == .aarch64 and builtin.cpu.arch.endian() == .little and builtin.zig_backend == .stage2_llvm;
const has_neon = is_aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
const has_sse2 = (is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse2)) or has_neon;
const has_ssse3 = (is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3)) or has_neon;

/// Eight-byte lanes need a second 16-byte displacement for every constant lane
/// shift, so on an SSE2-only profile the network only pays for itself once eight
/// lanes are amassed. Measured on the i9-13900K `baseline` build, 64-bit
/// compaction is 1.11x at four lanes and 1.18x/1.40x/1.71x/2.39x at
/// 8/16/32/64, while the matching exact-prefix store is 0.85x at four lanes,
/// so the shared entry starts at eight lanes and four-lane compaction keeps the
/// portable path.
fn wideOnlyAbove(comptime T: type, comptime N: usize) bool {
    return has_ssse3 or @sizeOf(T) < 8 or N >= 8;
}

/// Compaction claims every power-of-two lane count from 2 through 64 on an SSE2
/// x86_64 target. A single-lane vector has nothing to permute, so the portable
/// scalar path is exactly one select and stays.
pub fn supported(comptime T: type, comptime N: usize) bool {
    if (!has_sse2 or N < 2 or N > 64 or N * @sizeOf(T) > 512) return false;
    return wideOnlyAbove(T, N);
}

/// The exact-prefix store pays two overlapping moves plus a spill on top of the
/// compaction, which eight-byte lanes cannot amortise at eight lanes: the
/// measured `baseline` ratio is 0.93-1.05 there and 1.27-1.92 from sixteen lanes,
/// so the store entry claims sixteen lanes for eight-byte elements and follows
/// the compaction entry otherwise.
pub fn supportedStore(comptime T: type, comptime N: usize) bool {
    if (!supported(T, N)) return false;
    if (!has_ssse3 and @sizeOf(T) >= 8) return N >= 16;
    return true;
}

/// Expansion is gated harder than compaction because it needs a second network
/// pass to build the travel vector, and the two extra blend/clear legs per stage
/// are what the portable fallback avoids. On SSSE3/AVX2 profiles every shape from
/// eight lanes up is already owned by a table-driven block or by
/// `expand_group_x86`, so this entry only sees shapes without a block.
/// On an SSE2-only profile the measured `baseline` four-core ratio is
/// 0.99-1.10 at eight lanes, 0.78 for four-byte lanes at eight lanes, and
/// 1.18-4.38 from sixteen lanes up, while eight-byte lanes never exceed 1.00;
/// so the network claims sixteen lanes and narrower elements only.
pub fn supportedExpand(comptime T: type, comptime N: usize) bool {
    if (!has_sse2 or N > 64 or N * @sizeOf(T) > 512) return false;
    if (has_ssse3) return N >= 8;
    if (@sizeOf(T) >= 8) return false;
    return N >= 16;
}

fn Bits(comptime N: usize) type {
    return @Int(.unsigned, N);
}

fn steps(comptime N: usize) comptime_int {
    var count: comptime_int = 0;
    while ((@as(usize, 1) << count) < N) count += 1;
    return count;
}

inline fn shiftTowardLow(comptime T: type, comptime N: usize, comptime step: usize, value: @Vector(N, T), rest: T) @Vector(N, T) {
    const order = comptime blk: {
        @setEvalBranchQuota(20_000);
        var indices: [N]i32 = undefined;
        for (&indices, 0..) |*slot, lane| slot.* = if (lane + step < N) @intCast(lane + step) else ~@as(i32, 0);
        break :blk indices;
    };
    return @shuffle(T, value, @as(@Vector(N, T), @splat(rest)), order);
}

inline fn shiftTowardHigh(comptime T: type, comptime N: usize, comptime step: usize, value: @Vector(N, T), rest: T) @Vector(N, T) {
    const order = comptime blk: {
        @setEvalBranchQuota(20_000);
        var indices: [N]i32 = undefined;
        for (&indices, 0..) |*slot, lane| slot.* = if (lane >= step) @intCast(lane - step) else ~@as(i32, 0);
        break :blk indices;
    };
    return @shuffle(T, value, @as(@Vector(N, T), @splat(rest)), order);
}

inline fn laneIota(comptime N: usize) @Vector(N, u8) {
    return std.simd.iota(u8, N);
}

/// Bit `j` of each lane's travel distance, as a lane predicate.
inline fn travelBit(comptime N: usize, comptime j: usize, travel: @Vector(N, u8)) @Vector(N, bool) {
    const probe: @Vector(N, u8) = @splat(@as(u8, 1) << @intCast(j));
    return (travel & probe) != @as(@Vector(N, u8), @splat(0));
}

/// Distance each lane travels toward lower indices: lane - (selected lanes below it).
inline fn compactTravel(comptime N: usize, bits: Bits(N)) @Vector(N, u8) {
    const selected = laneSelected(N, bits);
    var below = selected;
    inline for (0..steps(N)) |j| {
        below +%= shiftTowardHigh(u8, N, 1 << j, below, 0);
    }
    // lane - below + selected is non-negative, but the intermediate wraps.
    return laneIota(N) -% below +% selected;
}

inline fn laneSelected(comptime N: usize, bits: Bits(N)) @Vector(N, u8) {
    const raw: @Vector(N, u1) = @bitCast(bits);
    return @intCast(raw);
}

inline fn selectedLanes(comptime N: usize, bits: Bits(N)) @Vector(N, bool) {
    const raw: @Vector(N, u1) = @bitCast(bits);
    return @bitCast(raw);
}

/// Stable compaction into the low lanes, positive zero in the suffix.
pub inline fn compress(comptime T: type, comptime N: usize, value: @Vector(N, T), bits: Bits(N)) @Vector(N, T) {
    if (comptime !supported(T, N)) @compileError("compact network requires an SSE2 x86_64 target and 1..64 lanes");
    var travel = compactTravel(N, bits);
    var result = value;
    inline for (0..steps(N)) |j| {
        const step = 1 << j;
        const source_travel = shiftTowardLow(u8, N, step, travel, 0);
        const source_values = shiftTowardLow(T, N, step, result, 0);
        const moving = travelBit(N, j, source_travel);
        result = @select(T, moving, source_values, result);
        travel = @select(u8, moving, source_travel, travel);
    }
    const count: u8 = @intCast(@popCount(bits));
    return @select(T, laneIota(N) < @as(@Vector(N, u8), @splat(count)), result, @as(@Vector(N, T), @splat(0)));
}

/// Inverse of `compress`: lane r moves to its original position, other lanes
/// receive `fill`.
pub inline fn expand(comptime T: type, comptime N: usize, compacted: @Vector(N, T), bits: Bits(N), fill: T) @Vector(N, T) {
    if (comptime !supported(T, N)) @compileError("expand network requires an SSE2 x86_64 target and 1..64 lanes");
    const count: u8 = @intCast(@popCount(bits));
    // Compacting the lane indices yields the original position of each rank.
    const positions = compress(u8, N, laneIota(N), bits);
    const live = laneIota(N) < @as(@Vector(N, u8), @splat(count));
    var travel = @select(u8, live, positions -% laneIota(N), @as(@Vector(N, u8), @splat(0)));
    var result = compacted;
    const zero_lanes: @Vector(N, T) = @splat(0);
    inline for (0..steps(N)) |index| {
        const j = steps(N) - 1 - index;
        const step = 1 << j;
        // A lane that steps aside is cleared unless a lower lane moves into it.
        const vacated = travelBit(N, j, travel);
        const stay_result: @Vector(N, T) = @select(T, vacated, zero_lanes, result);
        const stay_travel: @Vector(N, u8) = @select(u8, vacated, @as(@Vector(N, u8), @splat(0)), travel);
        const source_travel = shiftTowardHigh(u8, N, step, travel, 0);
        const source_values = shiftTowardHigh(T, N, step, result, 0);
        const moving = travelBit(N, j, source_travel);
        result = @select(T, moving, source_values, stay_result);
        travel = @select(u8, moving, source_travel, stay_travel);
    }
    return @select(T, selectedLanes(N, bits), result, @as(@Vector(N, T), @splat(fill)));
}

/// Number of power-of-two byte widths from `total` down to 1.
fn widthLevels(comptime total: usize) comptime_int {
    var count: comptime_int = 0;
    var width: usize = total;
    while (width >= 1) : (width /= 2) count += 1;
    return count;
}

/// Elements are copied as `block`-byte moves with one overlapping tail move, so
/// a prefix of any length up to `total` is written or read exactly, never past
/// its end. Blocks are capped at 32 bytes so LLVM keeps every move inline
/// instead of emitting an out-of-line `memcpy` call.
inline fn prefixBlock(comptime total: usize) usize {
    return @min(total, 32);
}

/// Write exactly dst.len elements at the start of dst from the compacted
/// vector, touching no byte at or past dst.len.
inline fn storePrefix(comptime T: type, comptime N: usize, dst: []T, value: @Vector(N, T)) void {
    const total = N * @sizeOf(T);
    const raw: [total]u8 = @bitCast(value);
    const destination = std.mem.sliceAsBytes(dst);
    const n = destination.len;
    const source: [*]const u8 = &raw;
    if (comptime total >= 32) {
        if (n >= 32) {
            var offset: usize = 0;
            while (offset + 32 <= n) : (offset += 32) {
                @as(*align(1) [32]u8, @ptrCast(destination.ptr + offset)).* = @as(*align(1) const [32]u8, @ptrCast(source + offset)).*;
            }
            const last = n - 32;
            @as(*align(1) [32]u8, @ptrCast(destination.ptr + last)).* = @as(*align(1) const [32]u8, @ptrCast(source + last)).*;
            return;
        }
    }
    inline for (0..widthLevels(@min(total, 16))) |level| {
        const width = @min(total, 16) >> level;
        if (n >= width) {
            const last = n - width;
            @as(*align(1) [width]u8, @ptrCast(destination.ptr)).* = source[0..width].*;
            @as(*align(1) [width]u8, @ptrCast(destination.ptr + last)).* = source[last..][0..width].*;
            return;
        }
    }
}

/// Read exactly src.len elements at the start of src into a zeroed scratch
/// window, touching no byte at or past src.len.
inline fn loadPrefix(comptime T: type, comptime N: usize, scratch: *[N * @sizeOf(T)]u8, src: []const u8) void {
    const total = N * @sizeOf(T);
    const n = src.len;
    const destination: [*]u8 = scratch;
    if (comptime total >= 32) {
        if (n >= 32) {
            var offset: usize = 0;
            while (offset + 32 <= n) : (offset += 32) {
                @as(*align(1) [32]u8, @ptrCast(destination + offset)).* = @as(*align(1) const [32]u8, @ptrCast(src.ptr + offset)).*;
            }
            const last = n - 32;
            @as(*align(1) [32]u8, @ptrCast(destination + last)).* = @as(*align(1) const [32]u8, @ptrCast(src.ptr + last)).*;
            return;
        }
    }
    inline for (0..widthLevels(@min(total, 16))) |level| {
        const width = @min(total, 16) >> level;
        if (n >= width) {
            const last = n - width;
            destination[0..width].* = @as(*align(1) const [width]u8, @ptrCast(src.ptr)).*;
            destination[last..][0..width].* = @as(*align(1) const [width]u8, @ptrCast(src.ptr + last)).*;
            return;
        }
    }
}

/// Exact prefix compaction store: writes strictly dst[0..count].
pub inline fn store(comptime T: type, comptime N: usize, dst: []T, value: @Vector(N, T), bits: Bits(N)) usize {
    if (comptime !supported(T, N)) @compileError("compact network store requires an SSE2 x86_64 target and 1..64 lanes");
    const count: usize = @popCount(bits);
    if (count == 0) {
        @branchHint(.unlikely);
        return 0;
    }
    std.debug.assert(dst.len >= count);
    storePrefix(T, N, dst[0..count], compress(T, N, value, bits));
    return count;
}

/// Exact prefix expansion load: reads strictly src[0..count].
pub inline fn load(comptime T: type, comptime N: usize, src: []const T, bits: Bits(N), fill: T) @Vector(N, T) {
    if (comptime !supported(T, N)) @compileError("expand network load requires an SSE2 x86_64 target and 1..64 lanes");
    const count: usize = @popCount(bits);
    if (count == 0) {
        @branchHint(.unlikely);
        return @splat(fill);
    }
    if (std.debug.runtime_safety) _ = src[0..count];
    // Only lanes 0..count-1 are read back; the padding lanes are clamped out of
    // the network's travel, so they never reach a selected output lane and do
    // not need zero init (which would become an out-of-line `memset` call).
    var compacted: @Vector(N, T) = undefined;
    loadPrefix(T, N, @ptrCast(&compacted), std.mem.sliceAsBytes(src[0..count]));
    return expand(T, N, compacted, bits, fill);
}
