const std = @import("std");
const z = @import("../root.zig");

const all_types = .{ u8, i8, u16, i16, u32, i32, f32, u64, i64, f64 };

fn nonIdempotentMap(comptime T: type) type {
    return struct {
        fn vector(comptime D: type, v: D.V) D.V {
            return switch (@typeInfo(T)) {
                .int => v *% D.splat(3) +% D.splat(7),
                .float => v * D.splat(0.5) + D.splat(1.25),
                else => unreachable,
            };
        }
        fn scalar(x: T) T {
            return switch (@typeInfo(T)) {
                .int => x *% 3 +% 7,
                .float => x * 0.5 + 1.25,
                else => unreachable,
            };
        }
    };
}

fn nonIdempotentZip(comptime T: type) type {
    return struct {
        fn vector(comptime D: type, a: D.V, b: D.V) D.V {
            return switch (@typeInfo(T)) {
                .int => (a *% D.splat(3)) +% b +% D.splat(5),
                .float => a * D.splat(0.5) + b + D.splat(1.25),
                else => unreachable,
            };
        }
        fn scalar(a: T, b: T) T {
            return switch (@typeInfo(T)) {
                .int => (a *% 3) +% b +% 5,
                .float => a * 0.5 + b + 1.25,
                else => unreachable,
            };
        }
    };
}

fn forbidSentinelMap(comptime T: type) type {
    return struct {
        fn vector(comptime D: type, v: D.V) D.V {
            switch (@typeInfo(T)) {
                .int => {
                    if (D.eq(v, D.splat(0)).any()) @panic("map callback observed fabricated zero lane");
                    return v +% D.splat(1);
                },
                .float => {
                    if (D.ne(v, v).any()) @panic("map callback observed fabricated NaN lane");
                    return v + D.splat(1.0);
                },
                else => unreachable,
            }
        }
    };
}

fn forbidSentinelZip(comptime T: type) type {
    return struct {
        fn vector(comptime D: type, a: D.V, b: D.V) D.V {
            switch (@typeInfo(T)) {
                .int => {
                    if (D.eq(a, D.splat(0)).any() or D.eq(b, D.splat(0)).any())
                        @panic("zip callback observed fabricated zero lane");
                    return a +% b;
                },
                .float => {
                    if (D.ne(a, a).any() or D.ne(b, b).any())
                        @panic("zip callback observed fabricated NaN lane");
                    return a + b;
                },
                else => unreachable,
            }
        }
    };
}

fn sampleVal(comptime T: type, i: usize, salt: usize) T {
    return switch (@typeInfo(T)) {
        .int => blk: {
            const raw: usize = 1 + ((i * 73 + salt * 19 + i / 7) % 120);
            break :blk @intCast(raw);
        },
        .float => @as(T, @floatFromInt(@as(i32, @intCast((i * 13 + salt * 7) % 97)) - 48)) * 0.25,
        else => unreachable,
    };
}

fn sentinelVal(comptime T: type) T {
    return switch (@typeInfo(T)) {
        .int => 42,
        .float => -99.5,
        else => unreachable,
    };
}

fn expectBitsEqual(comptime T: type, expected: T, actual: T) !void {
    const U = @Int(.unsigned, @bitSizeOf(T));
    try std.testing.expectEqual(@as(U, @bitCast(expected)), @as(U, @bitCast(actual)));
}

fn checkLength(comptime T: type, len: usize, src: []T, rhs: []T, dst: []T) !void {
    const M = nonIdempotentMap(T);
    const Z = nonIdempotentZip(T);
    const sent = sentinelVal(T);

    for (src[1 .. 1 + len], 0..) |*v, i| v.* = sampleVal(T, i, 1);
    for (rhs[1 .. 1 + len], 0..) |*v, i| v.* = sampleVal(T, i, 2);
    src[0] = sent;
    src[1 + len] = sent;
    rhs[0] = sent;
    rhs[1 + len] = sent;

    // 1. Disjoint map
    dst[0] = sent;
    dst[1 + len] = sent;
    @memset(dst[1 .. 1 + len], sent);
    try z.map(T, src[1 .. 1 + len], dst[1 .. 1 + len], M.vector);
    try expectBitsEqual(T, sent, dst[0]);
    try expectBitsEqual(T, sent, dst[1 + len]);
    for (0..len) |i| try expectBitsEqual(T, M.scalar(src[1 + i]), dst[1 + i]);

    // 2. Non-idempotent in-place map (dst == src)
    @memcpy(dst[1 .. 1 + len], src[1 .. 1 + len]);
    try z.map(T, dst[1 .. 1 + len], dst[1 .. 1 + len], M.vector);
    try expectBitsEqual(T, sent, dst[0]);
    try expectBitsEqual(T, sent, dst[1 + len]);
    for (0..len) |i| try expectBitsEqual(T, M.scalar(src[1 + i]), dst[1 + i]);

    // 3. Disjoint zip
    @memset(dst[1 .. 1 + len], sent);
    try z.zip(T, src[1 .. 1 + len], rhs[1 .. 1 + len], dst[1 .. 1 + len], Z.vector);
    try expectBitsEqual(T, sent, dst[0]);
    try expectBitsEqual(T, sent, dst[1 + len]);
    for (0..len) |i| try expectBitsEqual(T, Z.scalar(src[1 + i], rhs[1 + i]), dst[1 + i]);

    // 4. In-place zip (dst == a)
    @memcpy(dst[1 .. 1 + len], src[1 .. 1 + len]);
    try z.zip(T, dst[1 .. 1 + len], rhs[1 .. 1 + len], dst[1 .. 1 + len], Z.vector);
    try expectBitsEqual(T, sent, dst[0]);
    try expectBitsEqual(T, sent, dst[1 + len]);
    for (0..len) |i| try expectBitsEqual(T, Z.scalar(src[1 + i], rhs[1 + i]), dst[1 + i]);

    // 5. In-place zip (dst == b)
    @memcpy(dst[1 .. 1 + len], rhs[1 .. 1 + len]);
    try z.zip(T, src[1 .. 1 + len], dst[1 .. 1 + len], dst[1 .. 1 + len], Z.vector);
    try expectBitsEqual(T, sent, dst[0]);
    try expectBitsEqual(T, sent, dst[1 + len]);
    for (0..len) |i| try expectBitsEqual(T, Z.scalar(src[1 + i], rhs[1 + i]), dst[1 + i]);

    // 6. In-place zip (dst == a == b)
    @memcpy(dst[1 .. 1 + len], src[1 .. 1 + len]);
    try z.zip(T, dst[1 .. 1 + len], dst[1 .. 1 + len], dst[1 .. 1 + len], Z.vector);
    try expectBitsEqual(T, sent, dst[0]);
    try expectBitsEqual(T, sent, dst[1 + len]);
    for (0..len) |i| try expectBitsEqual(T, Z.scalar(src[1 + i], src[1 + i]), dst[1 + i]);

    // 7. Verify callback never sees fabricated zero/NaN lanes on short/tail lengths
    if (len <= 65) {
        try z.map(T, src[1 .. 1 + len], dst[1 .. 1 + len], forbidSentinelMap(T).vector);
        try z.zip(T, src[1 .. 1 + len], rhs[1 .. 1 + len], dst[1 .. 1 + len], forbidSentinelZip(T).vector);
    }
}

test "map and zip cover all 10 element types, lengths, disjoint and non-idempotent aliasing" {
    const alloc = std.testing.allocator;
    inline for (all_types) |T| {
        const stream_a = 16384 / @sizeOf(T);
        const stream_b = 32768 / @sizeOf(T);
        const stream_c = 65536 / @sizeOf(T);
        const max_len = stream_c + 5;
        const src = try alloc.alloc(T, max_len + 2);
        defer alloc.free(src);
        const rhs = try alloc.alloc(T, max_len + 2);
        defer alloc.free(rhs);
        const dst = try alloc.alloc(T, max_len + 2);
        defer alloc.free(dst);

        for (0..130) |len| try checkLength(T, len, src, rhs, dst);
        const extra = [_]usize{
            255,          256,      257,
            1023,         1024,     1025,
            stream_a - 1, stream_a, stream_a + 1,
            stream_b - 1, stream_b, stream_b + 1,
            stream_c - 1, stream_c, stream_c + 1,
        };
        for (extra) |len| try checkLength(T, len, src, rhs, dst);
    }
}

test "map and zip handle every starting alignment across all 10 element types" {
    inline for (all_types) |T| {
        const M = nonIdempotentMap(T);
        const Z = nonIdempotentZip(T);
        const offsets = 32 / @sizeOf(T);
        var src_buf: [68 + offsets]T align(32) = undefined;
        var rhs_buf: [68 + offsets]T align(32) = undefined;
        var dst_buf: [68 + offsets]T align(32) = undefined;

        for (0..offsets) |off| {
            for ([_]usize{ 0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 31, 32, 33, 63, 64, 65 }) |len| {
                const s = src_buf[off .. off + len];
                const b = rhs_buf[off .. off + len];
                const d = dst_buf[off .. off + len];
                for (s, 0..) |*v, i| v.* = sampleVal(T, i + off, 3);
                for (b, 0..) |*v, i| v.* = sampleVal(T, i + off, 5);

                try z.map(T, s, d, M.vector);
                for (0..len) |i| try expectBitsEqual(T, M.scalar(s[i]), d[i]);

                @memcpy(d, s);
                try z.map(T, d, d, M.vector);
                for (0..len) |i| try expectBitsEqual(T, M.scalar(s[i]), d[i]);

                try z.zip(T, s, b, d, Z.vector);
                for (0..len) |i| try expectBitsEqual(T, Z.scalar(s[i], b[i]), d[i]);

                @memcpy(d, s);
                try z.zip(T, d, b, d, Z.vector);
                for (0..len) |i| try expectBitsEqual(T, Z.scalar(s[i], b[i]), d[i]);
            }
        }
    }
}

test "map and zip evaluate at comptime and report LengthMismatch without mutating dst" {
    comptime {
        @setEvalBranchQuota(50_000);
        for (all_types) |T| {
            const M = nonIdempotentMap(T);
            const Z = nonIdempotentZip(T);
            var a: [19]T = undefined;
            var b: [19]T = undefined;
            var d: [19]T = undefined;
            for (&a, 0..) |*v, i| v.* = sampleVal(T, i, 1);
            for (&b, 0..) |*v, i| v.* = sampleVal(T, i, 2);

            z.map(T, &a, &d, M.vector) catch unreachable;
            for (0..19) |i| {
                const U = @Int(.unsigned, @bitSizeOf(T));
                if (@as(U, @bitCast(d[i])) != @as(U, @bitCast(M.scalar(a[i])))) @compileError("comptime map mismatch");
            }
            z.zip(T, &a, &b, &d, Z.vector) catch unreachable;
            for (0..19) |i| {
                const U = @Int(.unsigned, @bitSizeOf(T));
                if (@as(U, @bitCast(d[i])) != @as(U, @bitCast(Z.scalar(a[i], b[i])))) @compileError("comptime zip mismatch");
            }
        }
    }

    inline for (all_types) |T| {
        const M = nonIdempotentMap(T);
        const Z = nonIdempotentZip(T);
        const sent = sentinelVal(T);
        var a: [16]T = @splat(sampleVal(T, 1, 1));
        var b: [16]T = @splat(sampleVal(T, 2, 2));
        var d: [16]T = @splat(sent);

        try std.testing.expectError(error.LengthMismatch, z.map(T, a[0..16], d[0..15], M.vector));
        try std.testing.expectError(error.LengthMismatch, z.map(T, a[0..15], d[0..16], M.vector));
        try std.testing.expectError(error.LengthMismatch, z.zip(T, a[0..16], b[0..15], d[0..16], Z.vector));
        try std.testing.expectError(error.LengthMismatch, z.zip(T, a[0..16], b[0..16], d[0..15], Z.vector));
        try std.testing.expectError(error.LengthMismatch, z.zip(T, a[0..15], b[0..16], d[0..16], Z.vector));
        for (d) |v| try expectBitsEqual(T, sent, v);
    }
}
