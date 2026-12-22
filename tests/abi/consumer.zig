const std = @import("std");
const scalar = @import("scalar");

fn checkTransfer(comptime T: type, comptime name: []const u8, plan: *const scalar.Plan) !void {
    const U = @Int(.unsigned, @bitSizeOf(T));
    const sign = @as(U, 1) << (@bitSizeOf(T) - 1);
    const special: U = if (T == f32) 0x7fc12345 else if (T == f64) 0x7ff8123456789abc else 3;
    const signaling: U = if (T == f32) 0x7f812345 else if (T == f64) 0x7ff0123456789abc else 2;
    const patterns = [_]U{ 0, 1, std.math.maxInt(U), sign, sign - 1, special, signaling };
    var source: [20]T = undefined;
    var state: u64 = 0x123456789abcdef0;
    for (&source) |*value| {
        state = state *% 6364136223846793005 +% 1;
        value.* = @bitCast(@as(U, @truncate(state)));
    }
    const kernel = @field(scalar.Kernel, name);
    const selected = plan.explain(kernel, 0).selected;
    for (patterns) |bits| for (0..3) |offset| for (0..10) |length| for ([_]usize{ 0, 3, 10 }) |capacity| {
        const sentinel: T = @bitCast(@as(U, std.math.maxInt(U)));
        var output: [20]T = @splat(sentinel);
        var expected: [20]T = @splat(sentinel);
        const input = source[offset..][0..length];
        const destination = output[offset..][0..capacity];
        const n = @min(length, capacity);
        for (0..n) |i| expected[offset + i] = input[i];
        const before = scalar.observed(kernel, selected);
        const actual = @field(scalar.Plan, name)(plan, @bitCast(bits), input, destination);
        try std.testing.expectEqual(bits, @as(U, @bitCast(actual)));
        try std.testing.expectEqual(before + 1, scalar.observed(kernel, selected));
        try std.testing.expectEqualSlices(u8, std.mem.asBytes(&expected), std.mem.asBytes(&output));
    };
    // The public direct path uses the same ordinary Zig signature.
    var empty: [0]T = .{};
    for (patterns) |bits| {
        const actual = @field(scalar.direct, name)(@bitCast(bits), &empty, &empty);
        try std.testing.expectEqual(bits, @as(U, @bitCast(actual)));
    }
}

test "scalar ABI matrix preserves integer float bits slices and actual entries" {
    const baseline = try scalar.resolve(std.testing.io, .{});
    const available = try scalar.resolve(std.testing.io, .{ .pick = .available });
    inline for (.{ u8, i8, u16, i16, u32, i32, u64, i64, usize, isize, f32, f64 }, .{ "u8Value", "i8Value", "u16Value", "i16Value", "u32Value", "i32Value", "u64Value", "i64Value", "usizeValue", "isizeValue", "f32Value", "f64Value" }) |T, name| {
        try checkTransfer(T, name, &baseline);
        try checkTransfer(T, name, &available);
        const report = available.explain(@field(scalar.Kernel, name), 0);
        std.debug.print("scalar_abi type={s} mode={s} selected={s} backend={s} cases=1260 id={s}\n", .{ @typeName(T), @tagName(scalar.Manifest.mode), @tagName(report.selected), report.backend, scalar.build_id });
    }
}

fn integerResult(plan: *const scalar.Plan) u64 {
    return plan.integerRegisters(255, -128, 65535, -32768, 0xffffffff, -2147483648, 0xfedcba9876543210, std.math.minInt(i64), std.math.maxInt(usize), std.math.minInt(isize));
}

fn mixedResult(plan: *const scalar.Plan) u64 {
    return plan.mixedRegisters(0xa5, @bitCast(@as(u32, 0x7fc12345)), 0xfedcba9876543210, @bitCast(@as(u64, 0xfff0123456789abc)), -12345, -0.0, std.math.maxInt(usize), -0.0, std.math.minInt(i64), @bitCast(@as(u32, 1)), 0x80000001, std.math.inf(f64));
}

test "scalar ABI register spills mixed classes and void result" {
    const baseline = try scalar.resolve(std.testing.io, .{});
    const available = try scalar.resolve(std.testing.io, .{ .pick = .available });
    // Frozen scalar references, calculated from the declared argument bits.
    const expected_integer: u64 = if (@bitSizeOf(usize) == 64) 0xe3651c807c473da6 else 0xe3650c7f83b8d2a6;
    const expected_mixed: u64 = if (@bitSizeOf(usize) == 64) 0x85346d9de63fabf9 else 0x45346d9dd9c05406;
    for ([_]*const scalar.Plan{ &baseline, &available }) |plan| {
        const integer_profile = plan.explain(.integerRegisters, 0).selected;
        const integer_before = scalar.observed(.integerRegisters, integer_profile);
        try std.testing.expectEqual(expected_integer, integerResult(plan));
        try std.testing.expectEqual(integer_before + 1, scalar.observed(.integerRegisters, integer_profile));
        const mixed_profile = plan.explain(.mixedRegisters, 0).selected;
        const mixed_before = scalar.observed(.mixedRegisters, mixed_profile);
        try std.testing.expectEqual(expected_mixed, mixedResult(plan));
        try std.testing.expectEqual(mixed_before + 1, scalar.observed(.mixedRegisters, mixed_profile));
        const floating_profile = plan.explain(.floatingRegisters, 0).selected;
        const floating_before = scalar.observed(.floatingRegisters, floating_profile);
        try std.testing.expectEqual(@as(f64, 55), plan.floatingRegisters(1, 2, 3, 4, 5, 6, 7, 8, 9, 10));
        try std.testing.expectEqual(floating_before + 1, scalar.observed(.floatingRegisters, floating_profile));
        var output: [11]u64 = @splat(0);
        const void_profile = plan.explain(.noResult, 0).selected;
        const void_before = scalar.observed(.noResult, void_profile);
        plan.noResult(output[1..10], 0xfedcba9876543210);
        plan.noResult(output[0..0], 1);
        try std.testing.expectEqual(void_before + 2, scalar.observed(.noResult, void_profile));
        try std.testing.expectEqual(@as(u64, 0), output[0]);
        try std.testing.expectEqual(@as(u64, 0), output[10]);
        for (output[1..10]) |value| try std.testing.expectEqual(@as(u64, 0xfedcba9876543210), value);
    }
}

test "scalar ABI interleaves slice pairs and floating integer registers" {
    const baseline = try scalar.resolve(std.testing.io, .{});
    const available = try scalar.resolve(std.testing.io, .{ .pick = .available });
    const source = [_]f32{ -0.5, 0.25, 1, -2 };
    const reference = [_]f64{ -4, -2.5, -1, -7 };
    for ([_]*const scalar.Plan{ &baseline, &available }) |plan| {
        const selected = plan.explain(.interleavedSlices, 0).selected;
        for (0..5) |length| for (0..5) |capacity| {
            var tags: [6]u16 = @splat(0xffff);
            var output: [6]f64 = @splat(999);
            const before = scalar.observed(.interleavedSlices, selected);
            const actual = plan.interleavedSlices(117, source[0..length], 2, tags[1..][0..capacity], -3, output[1..][0..capacity]);
            try std.testing.expectEqual(@as(f32, if (length == 0) 0 else -0.5), actual);
            try std.testing.expectEqual(before + 1, scalar.observed(.interleavedSlices, selected));
            const n = @min(length, capacity);
            for (0..6) |i| {
                try std.testing.expectEqual(if (i >= 1 and i <= n) @as(u16, @intCast(116 + i)) else @as(u16, 0xffff), tags[i]);
                try std.testing.expectEqual(if (i >= 1 and i <= n) reference[i - 1] else @as(f64, 999), output[i]);
            }
        };
    }
}
