//! Group-wise expansion and expansion loads for lane counts beyond the shapes a
//! single table-driven block owns.
//!
//! A vector wider than one `VPSHUFB`/`VPERMD` group is split into independent
//! groups. Each group is expanded by the existing table-driven backend for that
//! group width and the groups are concatenated. Because every group consumes
//! exactly `popcount(group mask)` dense elements, `expandLoad` advances its
//! source cursor by that count and never reads outside the dense prefix.
//!
//! Shapes at or below a single group are left to the backend that already owns
//! them, and the shapes at one to four lanes are left to the branchless scalar
//! fallback: at that width the fallback unrolls to a handful of selects and is
//! measurably faster than any table lookup (see the recorded negative result).

const std = @import("std");
const builtin = @import("builtin");
const expand_x86 = @import("expand_x86.zig");
const compact_sse = @import("compact_sse_x86.zig");
const compact_aarch64 = @import("compact_aarch64.zig");

const is_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const is_aarch64 = builtin.cpu.arch == .aarch64 and builtin.cpu.arch.endian() == .little and builtin.zig_backend == .stage2_llvm;
const has_ssse3 = (is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3)) or
    (is_aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon));

/// Widest group a table-driven backend owns for this element type.
fn blockLanes(comptime T: type, comptime N: usize) usize {
    @setEvalBranchQuota(100_000);
    inline for (.{ 32, 16, 8, 4, 2 }) |lanes| {
        if (comptime lanes <= N) {
            if (comptime expand_x86.supported(T, lanes) or compact_sse.supported(T, lanes) or compact_aarch64.supported(T, lanes)) return lanes;
        }
    }
    return 0;
}

pub fn supported(comptime T: type, comptime N: usize) bool {
    if (!has_ssse3) return false;
    const group = comptime blockLanes(T, N);
    return group != 0 and N > group;
}

inline fn blockExpand(comptime T: type, comptime G: usize, value: @Vector(G, T), bits: @Int(.unsigned, G), fill: T) @Vector(G, T) {
    if (comptime expand_x86.supported(T, G)) return expand_x86.expand(T, G, value, bits, fill);
    if (comptime compact_aarch64.supported(T, G)) return compact_aarch64.expand(T, G, value, bits, fill);
    return compact_sse.expand(T, G, value, bits, fill);
}

inline fn blockLoad(comptime T: type, comptime G: usize, src: []const T, bits: @Int(.unsigned, G), fill: T) @Vector(G, T) {
    if (comptime expand_x86.supported(T, G)) return expand_x86.load(T, G, src, bits, fill);
    if (comptime compact_aarch64.supported(T, G)) return compact_aarch64.load(T, G, src, bits, fill);
    return compact_sse.load(T, G, src, bits, fill);
}

/// Inverse of `compress`: lane r lands at its original position, other lanes
/// receive `fill`. The compacted ranks occupy the low lanes of one register, so
/// they are spilled once and read back through the same grouped dense-prefix
/// path the memory entry uses.
pub inline fn expand(comptime T: type, comptime N: usize, value: @Vector(N, T), bits: @Int(.unsigned, N), fill: T) @Vector(N, T) {
    if (comptime !supported(T, N)) @compileError("group expand requires SSSE3 and a splittable block shape");
    var dense: [N]T = value;
    return load(T, N, dense[0..], bits, fill);
}

/// Reads the first `popcount(bits)` dense elements into the selected lanes.
pub inline fn load(comptime T: type, comptime N: usize, src: []const T, bits: @Int(.unsigned, N), fill: T) @Vector(N, T) {
    if (comptime !supported(T, N)) @compileError("group expandLoad requires SSSE3 and a splittable block shape");
    const G = comptime blockLanes(T, N);
    const groups = N / G;
    var joined: [N]T = undefined;
    var offset: usize = 0;
    inline for (0..groups) |index| {
        const group_bits: @Int(.unsigned, G) = @truncate(bits >> @intCast(index * G));
        joined[index * G ..][0..G].* = blockLoad(T, G, src[offset..], group_bits, fill);
        offset += @popCount(group_bits);
    }
    return joined;
}
