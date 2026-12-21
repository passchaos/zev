const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

test "aarch64 TBL zeros every out-of-range byte index" {
    if (comptime builtin.cpu.arch != .aarch64 or !std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon)) return error.SkipZigTest;
    var table: [16]u8 = undefined;
    for (&table, 0..) |*value, lane| value.* = @intCast(lane + 1);
    for (0..256) |start| {
        var indices: [16]u8 = undefined;
        for (&indices, 0..) |*index, lane| index.* = @truncate(start + lane);
        const actual: [16]u8 = z.intrinsics.aarch64.tableLookup(table, indices);
        for (indices, 0..) |index, lane| try std.testing.expectEqual(if (index < 16) table[index] else @as(u8, 0), actual[lane]);
    }
}

test "x86 PSHUFB keeps raw low-nibble and high-bit-zero semantics" {
    if (comptime builtin.cpu.arch != .x86_64 or !std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3)) return error.SkipZigTest;
    var table: [16]u8 = undefined;
    for (&table, 0..) |*value, lane| value.* = @intCast(lane + 1);
    for (0..256) |start| {
        var indices: [16]u8 = undefined;
        for (&indices, 0..) |*index, lane| index.* = @truncate(start + lane);
        const actual: [16]u8 = z.intrinsics.x86.shuffleBytes(table, indices);
        for (indices, 0..) |index, lane| try std.testing.expectEqual(if (index & 0x80 == 0) table[index & 15] else @as(u8, 0), actual[lane]);
    }
}

test "x86 SSE2 high multiplication and rounded average match wide scalar arithmetic" {
    if (comptime builtin.cpu.arch != .x86_64 or !std.Target.x86.featureSetHas(builtin.cpu.features, .sse2)) return error.SkipZigTest;
    var state: u64 = 0x12345678;
    for (0..256) |_| {
        var a: [8]u16 = undefined;
        var b: [8]u16 = undefined;
        for (0..8) |lane| {
            state = state *% 6364136223846793005 +% 1;
            a[lane] = @truncate(state >> 24);
            state = state *% 6364136223846793005 +% 1;
            b[lane] = @truncate(state >> 24);
        }
        const ua: @Vector(8, u16) = a;
        const ub: @Vector(8, u16) = b;
        const high: [8]u16 = z.intrinsics.x86.mulHighU16(ua, ub);
        const signed_high: [8]i16 = z.intrinsics.x86.mulHighI16(@bitCast(ua), @bitCast(ub));
        const average: [8]u16 = z.intrinsics.x86.averageU16(ua, ub);
        const aa: [16]u8 = @bitCast(ua);
        const bb: [16]u8 = @bitCast(ub);
        const byte_average: [16]u8 = z.intrinsics.x86.averageU8(@bitCast(ua), @bitCast(ub));
        for (0..8) |lane| {
            try std.testing.expectEqual(@as(u16, @intCast(@as(u32, a[lane]) * b[lane] / 65536)), high[lane]);
            const left: i16 = @bitCast(a[lane]);
            const right: i16 = @bitCast(b[lane]);
            try std.testing.expectEqual(@as(i16, @intCast(@divFloor(@as(i32, left) * right, 65536))), signed_high[lane]);
            try std.testing.expectEqual(@as(u16, @intCast((@as(u32, a[lane]) + b[lane] + 1) / 2)), average[lane]);
        }
        for (0..16) |lane| try std.testing.expectEqual(@as(u8, @intCast((@as(u16, aa[lane]) + bb[lane] + 1) / 2)), byte_average[lane]);
    }
}

test "aarch64 UADDLV preserves the widened sum of all sixteen bytes" {
    if (comptime builtin.cpu.arch != .aarch64 or !std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon)) return error.SkipZigTest;
    const patterns = [_]u8{ 0, 1, 127, 128, 255 };
    for (patterns) |value| try std.testing.expectEqual(@as(u16, value) * 16, z.intrinsics.aarch64.sumU8(@splat(value)));
    var values: [16]u8 = undefined;
    var expected: u16 = 0;
    for (0..16) |lane| {
        values[lane] = @intCast(lane * 17);
        expected += values[lane];
    }
    try std.testing.expectEqual(expected, z.intrinsics.aarch64.sumU8(values));
}

fn carrylessReference(a: u64, b: u64) u128 {
    var result: u128 = 0;
    for (0..64) |i| if (b & (@as(u64, 1) << @as(u6, @intCast(i))) != 0) {
        result ^= @as(u128, a) << @as(u7, @intCast(i));
    };
    return result;
}

test "x86 PCLMULQDQ matches polynomial reference for all lane selectors" {
    if (comptime builtin.cpu.arch != .x86_64 or !std.Target.x86.featureSetHas(builtin.cpu.features, .pclmul)) return error.SkipZigTest;
    const inputs = [_]u64{ 0, 1, 0x8000000000000000, 0xffffffffffffffff, 0x123456789abcdef0 };
    for (inputs) |x| for (inputs) |y| {
        const a: @Vector(2, u64) = .{ x, y };
        const b: @Vector(2, u64) = .{ y, x };
        inline for (0..2) |ai| inline for (0..2) |bi| {
            const actual: u128 = @bitCast(z.intrinsics.x86.carrylessMul(a, b, ai, bi));
            try std.testing.expectEqual(carrylessReference(a[ai], b[bi]), actual);
        };
    };
}

test "aarch64 UDOT and SDOT match wrapping group-of-four scalar accumulation" {
    if (comptime builtin.cpu.arch != .aarch64 or !std.Target.aarch64.featureSetHas(builtin.cpu.features, .dotprod)) return error.SkipZigTest;
    const a = [_]u8{ 0, 1, 127, 128, 255, 254, 253, 252, 1, 2, 3, 4, 7, 8, 9, 10 };
    const b = [_]u8{ 255, 128, 127, 1, 255, 254, 253, 252, 9, 8, 7, 6, 5, 4, 3, 2 };
    const ua: @Vector(16, u8) = a;
    const ub: @Vector(16, u8) = b;
    const accum = [_]u32{ 0, 0xfffffff0, 17, 100 };
    const actual: [4]u32 = z.intrinsics.aarch64.dotU8(accum, ua, ub);
    const signed_actual: [4]i32 = z.intrinsics.aarch64.dotI8(@bitCast(@as(@Vector(4, u32), accum)), @bitCast(ua), @bitCast(ub));
    for (0..4) |group| {
        var expected = accum[group];
        var signed_expected: i32 = @bitCast(accum[group]);
        for (0..4) |lane| {
            const i = group * 4 + lane;
            expected +%= @as(u32, a[i]) * @as(u32, b[i]);
            signed_expected +%= @as(i32, @as(i8, @bitCast(a[i]))) * @as(i32, @as(i8, @bitCast(b[i])));
        }
        try std.testing.expectEqual(expected, actual[group]);
        try std.testing.expectEqual(signed_expected, signed_actual[group]);
    }
}
