//! ICUZ countCodepoints contract: count starts, without validating UTF-8.
const z = @import("zev");
const std = @import("std");
const builtin = @import("builtin");

pub fn countStarts(bytes: []const u8) usize {
    return z.countIf(u8, bytes, starts);
}

/// Explicit candidate: compile it into a case, then calibrate prefer_from.
pub fn countOptimized(bytes: []const u8) usize {
    if (@inComptime()) return scalar(bytes);
    if (comptime builtin.cpu.arch == .aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon))
        return countNeon(bytes);
    return z.countIf(u8, bytes, starts);
}

/// The byte predicate has a safe scalar tail; no inactive lane is evaluated.
/// This explicit kernel backend keeps generic Mask/countIf optimizable.
inline fn countNeon(bytes: []const u8) usize {
    const D = z.Block(u8, .{ .fixed = 16 });
    if (bytes.len < 4) return @call(.always_inline, scalar, .{bytes});
    if (bytes.len < D.N) return scalarPairs(bytes);
    var first: usize = 0;
    var second: usize = 0;
    var offset: usize = 0;
    while (bytes.len - offset >= D.N * 2) : (offset += D.N * 2) {
        const a = starts(D, D.load(bytes[offset..]));
        const b = starts(D, D.load(bytes[offset + D.N ..]));
        first += z.intrinsics.aarch64.sumU8(@intFromBool(a.lanes));
        second += z.intrinsics.aarch64.sumU8(@intFromBool(b.lanes));
    }
    if (bytes.len - offset >= D.N) {
        first += z.intrinsics.aarch64.sumU8(@intFromBool(starts(D, D.load(bytes[offset..])).lanes));
        offset += D.N;
    }
    return first + second + scalar(bytes[offset..]);
}

inline fn scalarPairs(bytes: []const u8) usize {
    var first: usize = 0;
    var second: usize = 0;
    var offset: usize = 0;
    while (bytes.len - offset >= 2) : (offset += 2) {
        first += @intFromBool(bytes[offset] & 0xc0 != 0x80);
        second += @intFromBool(bytes[offset + 1] & 0xc0 != 0x80);
    }
    if (offset != bytes.len) first += @intFromBool(bytes[offset] & 0xc0 != 0x80);
    return first + second;
}

fn starts(comptime D: type, value: D.V) D.Mask {
    return D.ne(value & D.splat(0xc0), D.splat(0x80));
}

pub fn scalar(bytes: []const u8) usize {
    var count: usize = 0;
    for (bytes) |byte| count += @intFromBool(byte & 0xc0 != 0x80);
    return count;
}

/// The fixed-width implementation used by ICUZ, for a separate comparison.
pub fn fixed32(bytes: []const u8) usize {
    var count: usize = 0;
    var offset: usize = 0;
    while (bytes.len - offset >= 32) : (offset += 32) {
        const values: @Vector(32, u8) = bytes[offset..][0..32].*;
        const continuation = (values & @as(@Vector(32, u8), @splat(0xc0))) == @as(@Vector(32, u8), @splat(0x80));
        count += 32 - @popCount(@as(u32, @bitCast(continuation)));
    }
    return count + scalar(bytes[offset..]);
}
