const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

fn polynomial(a: u64, b: u64) u128 {
    var result: u128 = 0;
    for (0..64) |bit| if (b & (@as(u64, 1) << @as(u6, @intCast(bit))) != 0) {
        result ^= @as(u128, a) << @as(u7, @intCast(bit));
    };
    return result;
}
fn product(a: @Vector(2, u64), b: @Vector(2, u64), comptime ia: u1, comptime ib: u1) @Vector(2, u64) {
    return if (comptime builtin.cpu.arch == .x86_64) z.intrinsics.x86.carrylessMul(a, b, ia, ib) else z.intrinsics.aarch64.carrylessMul(a, b, ia, ib);
}

test "native carryless multiplication matches all lane selections and high bits" {
    const supported = comptime (builtin.cpu.arch == .x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .pclmul)) or
        (builtin.cpu.arch == .aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .aes));
    if (comptime !supported) return error.SkipZigTest;
    const patterns = [_]u64{ 0, 1, 2, 0x8000000000000000, 0xffffffffffffffff, 0xaaaaaaaaaaaaaaaa, 0x5555555555555555, 0x0123456789abcdef };
    for (patterns, 0..) |left, i| for (patterns, 0..) |right, j| {
        const a: @Vector(2, u64) = .{ left, patterns[(i + 3) % patterns.len] };
        const b: @Vector(2, u64) = .{ right, patterns[(j + 5) % patterns.len] };
        std.mem.doNotOptimizeAway(&a);
        std.mem.doNotOptimizeAway(&b);
        inline for (0..2) |ia| inline for (0..2) |ib| {
            const actual: u128 = @bitCast(product(a, b, @intCast(ia), @intCast(ib)));
            try std.testing.expectEqual(polynomial(a[ia], b[ib]), actual);
        };
    };
}

test "native CRC32C word matches the bytewise polynomial recurrence" {
    const supported = comptime (builtin.cpu.arch == .aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .crc)) or
        (builtin.cpu.arch == .x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2));
    if (comptime !supported) return error.SkipZigTest;
    for ([_]u32{ 0, 1, 0xffffffff, 0xdeadbeef }) |initial| for ([_]u64{ 0, 1, 0xffffffffffffffff, 0x8000000000000000, 0x0123456789abcdef }) |word| {
        var expected = initial;
        for (0..8) |index| {
            expected ^= @as(u8, @truncate(word >> @as(u6, @intCast(index * 8))));
            for (0..8) |_| expected = (expected >> 1) ^ (0x82f63b78 & (0 -% (expected & 1)));
        }
        std.mem.doNotOptimizeAway(&word);
        const actual = if (comptime builtin.cpu.arch == .aarch64) z.intrinsics.aarch64.crc32CWord(initial, word) else z.intrinsics.x86.crc32CWord(initial, word);
        try std.testing.expectEqual(expected, actual);
    };
}

test "native CRC bytes preserve independent IEEE and Castagnoli polynomials" {
    const supported = comptime (builtin.cpu.arch == .aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .crc)) or
        (builtin.cpu.arch == .x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2));
    if (comptime !supported) return error.SkipZigTest;
    for ([_]u32{ 0, 0xffffffff, 0xdeadbeef }) |initial| for (0..256) |value| {
        const byte: u8 = @intCast(value);
        var castagnoli = initial ^ byte;
        var ieee = initial ^ byte;
        for (0..8) |_| {
            castagnoli = (castagnoli >> 1) ^ (0x82f63b78 & (0 -% (castagnoli & 1)));
            ieee = (ieee >> 1) ^ (0xedb88320 & (0 -% (ieee & 1)));
        }
        const actual = if (comptime builtin.cpu.arch == .aarch64) z.intrinsics.aarch64.crc32CByte(initial, byte) else z.intrinsics.x86.crc32CByte(initial, byte);
        try std.testing.expectEqual(castagnoli, actual);
        if (comptime builtin.cpu.arch == .aarch64) try std.testing.expectEqual(ieee, z.intrinsics.aarch64.crc32Byte(initial, byte));
    };
}

test "x86 256-bit VPCLMULQDQ matches polynomial reference in both 128-bit lanes" {
    const supported = comptime builtin.cpu.arch == .x86_64 and
        builtin.zig_backend == .stage2_llvm and
        std.Target.x86.featureSetHas(builtin.cpu.features, .avx) and
        std.Target.x86.featureSetHas(builtin.cpu.features, .vpclmulqdq);
    if (comptime !supported) return error.SkipZigTest;
    const patterns = [_]u64{ 0, 1, 2, 0x8000000000000000, 0xffffffffffffffff, 0x0123456789abcdef };
    for (patterns, 0..) |p0, i| for (patterns, 0..) |p1, j| {
        const a: @Vector(4, u64) = .{ p0, patterns[(i + 1) % patterns.len], patterns[(i + 2) % patterns.len], patterns[(i + 3) % patterns.len] };
        const b: @Vector(4, u64) = .{ p1, patterns[(j + 2) % patterns.len], patterns[(j + 4) % patterns.len], patterns[(j + 5) % patterns.len] };
        std.mem.doNotOptimizeAway(&a);
        std.mem.doNotOptimizeAway(&b);
        inline for (0..2) |ia| inline for (0..2) |ib| {
            const actual = z.intrinsics.x86.carrylessMul256(a, b, @intCast(ia), @intCast(ib));
            const lo: u128 = @bitCast(@Vector(2, u64){ actual[0], actual[1] });
            const hi: u128 = @bitCast(@Vector(2, u64){ actual[2], actual[3] });
            try std.testing.expectEqual(polynomial(a[ia], b[ib]), lo);
            try std.testing.expectEqual(polynomial(a[2 + ia], b[2 + ib]), hi);
        };
    };
}

test "x86 CRC32C 64-bit, 32-bit, and 16-bit helpers match bytewise recurrence" {
    const supported = comptime builtin.cpu.arch == .x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2);
    if (comptime !supported) return error.SkipZigTest;
    for ([_]u32{ 0, 1, 0xffffffff, 0xdeadbeef }) |initial| {
        for ([_]u64{ 0, 1, 0xffffffffffffffff, 0x0123456789abcdef }) |word| {
            var expected64 = initial;
            for (0..8) |index| {
                expected64 ^= @as(u8, @truncate(word >> @as(u6, @intCast(index * 8))));
                for (0..8) |_| expected64 = (expected64 >> 1) ^ (0x82f63b78 & (0 -% (expected64 & 1)));
            }
            const actual64 = z.intrinsics.x86.crc32CWord64(initial, word);
            try std.testing.expectEqual(@as(u64, expected64), actual64);

            const dword: u32 = @truncate(word);
            var expected32 = initial;
            for (0..4) |index| {
                expected32 ^= @as(u8, @truncate(dword >> @as(u5, @intCast(index * 8))));
                for (0..8) |_| expected32 = (expected32 >> 1) ^ (0x82f63b78 & (0 -% (expected32 & 1)));
            }
            try std.testing.expectEqual(expected32, z.intrinsics.x86.crc32CDword(initial, dword));

            const half: u16 = @truncate(word);
            var expected16 = initial;
            for (0..2) |index| {
                expected16 ^= @as(u8, @truncate(half >> @as(u4, @intCast(index * 8))));
                for (0..8) |_| expected16 = (expected16 >> 1) ^ (0x82f63b78 & (0 -% (expected16 & 1)));
            }
            try std.testing.expectEqual(expected16, z.intrinsics.x86.crc32CShort(initial, half));
        }
    }
}
