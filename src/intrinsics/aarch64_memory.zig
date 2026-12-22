const std = @import("std");
const builtin = @import("builtin");

fn Vector(comptime T: type, comptime channels: usize, comptime bytes: usize) type {
    @import("../block.zig").requireElement(T);
    if (builtin.cpu.arch != .aarch64 or !std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon))
        @compileError("zev NEON interleaved memory requires an aarch64 object with neon");
    if (channels != 2 and channels != 3 and channels != 4)
        @compileError("zev NEON interleaved memory requires 2, 3 or 4 channels");
    if (bytes == 8 and @sizeOf(T) == 8) @compileError("zev NEON 64-bit structure memory requires elements up to 32 bits");
    return @Vector(bytes / @sizeOf(T), T);
}

fn arrangement(comptime T: type, comptime bytes: usize) []const u8 {
    if (bytes == 8) return switch (@sizeOf(T)) {
        1 => "8b",
        2 => "4h",
        4 => "2s",
        else => unreachable,
    };
    return switch (@sizeOf(T)) {
        1 => "16b",
        2 => "8h",
        4 => "4s",
        8 => "2d",
        else => unreachable,
    };
}

/// One NEON structure load. Only element alignment and channels*bytes are required.
inline fn loadInterleaved(comptime T: type, comptime channels: usize, comptime bytes: usize, src: []const T) [channels]Vector(T, channels, bytes) {
    const V = Vector(T, channels, bytes);
    std.debug.assert(src.len >= channels * @typeInfo(V).vector.len);
    var a: V = undefined;
    var b: V = undefined;
    if (channels == 2) {
        asm volatile ("ld2 {v0." ++ arrangement(T, bytes) ++ ", v1." ++ arrangement(T, bytes) ++ "}, [%[ptr]]"
            : [a] "={v0}" (a),
              [b] "={v1}" (b),
            : [ptr] "r" (src.ptr),
            : .{ .memory = true });
        return .{ a, b };
    }
    var c: V = undefined;
    if (channels == 3) {
        asm volatile ("ld3 {v0." ++ arrangement(T, bytes) ++ ", v1." ++ arrangement(T, bytes) ++ ", v2." ++ arrangement(T, bytes) ++ "}, [%[ptr]]"
            : [a] "={v0}" (a),
              [b] "={v1}" (b),
              [c] "={v2}" (c),
            : [ptr] "r" (src.ptr),
            : .{ .memory = true });
        return .{ a, b, c };
    }
    var d: V = undefined;
    asm volatile ("ld4 {v0." ++ arrangement(T, bytes) ++ ", v1." ++ arrangement(T, bytes) ++ ", v2." ++ arrangement(T, bytes) ++ ", v3." ++ arrangement(T, bytes) ++ "}, [%[ptr]]"
        : [a] "={v0}" (a),
          [b] "={v1}" (b),
          [c] "={v2}" (c),
          [d] "={v3}" (d),
        : [ptr] "r" (src.ptr),
        : .{ .memory = true });
    return .{ a, b, c, d };
}

/// One NEON structure store. Writes exactly channels*bytes.
inline fn storeInterleaved(comptime T: type, comptime channels: usize, comptime bytes: usize, dst: []T, values: [channels]Vector(T, channels, bytes)) void {
    std.debug.assert(dst.len >= channels * @typeInfo(Vector(T, channels, bytes)).vector.len);
    if (channels == 2) {
        asm volatile ("st2 {v0." ++ arrangement(T, bytes) ++ ", v1." ++ arrangement(T, bytes) ++ "}, [%[ptr]]"
            :
            : [ptr] "r" (dst.ptr),
              [a] "{v0}" (values[0]),
              [b] "{v1}" (values[1]),
            : .{ .memory = true });
    } else if (channels == 3) {
        asm volatile ("st3 {v0." ++ arrangement(T, bytes) ++ ", v1." ++ arrangement(T, bytes) ++ ", v2." ++ arrangement(T, bytes) ++ "}, [%[ptr]]"
            :
            : [ptr] "r" (dst.ptr),
              [a] "{v0}" (values[0]),
              [b] "{v1}" (values[1]),
              [c] "{v2}" (values[2]),
            : .{ .memory = true });
    } else {
        asm volatile ("st4 {v0." ++ arrangement(T, bytes) ++ ", v1." ++ arrangement(T, bytes) ++ ", v2." ++ arrangement(T, bytes) ++ ", v3." ++ arrangement(T, bytes) ++ "}, [%[ptr]]"
            :
            : [ptr] "r" (dst.ptr),
              [a] "{v0}" (values[0]),
              [b] "{v1}" (values[1]),
              [c] "{v2}" (values[2]),
              [d] "{v3}" (values[3]),
            : .{ .memory = true });
    }
}

/// Full 128-bit NEON channel vectors, with element alignment only.
pub inline fn loadInterleaved128(comptime T: type, comptime channels: usize, src: []const T) [channels]Vector(T, channels, 16) {
    return loadInterleaved(T, channels, 16, src);
}
pub inline fn storeInterleaved128(comptime T: type, comptime channels: usize, dst: []T, values: [channels]Vector(T, channels, 16)) void {
    storeInterleaved(T, channels, 16, dst, values);
}
/// Full 64-bit NEON channel vectors for narrow exact blocks.
pub inline fn loadInterleaved64(comptime T: type, comptime channels: usize, src: []const T) [channels]Vector(T, channels, 8) {
    return loadInterleaved(T, channels, 8, src);
}
pub inline fn storeInterleaved64(comptime T: type, comptime channels: usize, dst: []T, values: [channels]Vector(T, channels, 8)) void {
    storeInterleaved(T, channels, 8, dst, values);
}
