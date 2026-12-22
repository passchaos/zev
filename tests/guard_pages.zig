const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

fn starts(comptime D: type, x: D.V) D.Mask {
    return D.ne(x & D.splat(0xc0), D.splat(0x80));
}
fn identity(comptime D: type, x: D.V) D.V {
    return x;
}

test "SIMD tails never read or write a neighboring protected page" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const input_mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(input_mapping);
    const output_mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(output_mapping);
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(input_mapping.ptr + page)), page, .{ .READ = true, .WRITE = true }));
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(output_mapping.ptr + page)), page, .{ .READ = true, .WRITE = true }));
    const input = input_mapping[page..][0..page];
    const output = output_mapping[page..][0..page];
    @memset(input, 0x81);
    for (0..130) |len| {
        const src = input[page - len ..];
        const dst = output[page - len ..];
        @memset(output, 99);
        try std.testing.expectEqual(@as(usize, 0), z.countIf(u8, src, starts));
        try std.testing.expect(z.findFirst(u8, src, starts) == null);
        try z.map(u8, src, dst, identity);
        try std.testing.expectEqualSlices(u8, src, dst);
        try std.testing.expectEqual(@as(u8, 99), output[page - len - 1]);
        inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |n| {
            const D = z.Block(u8, .{ .fixed = n });
            @memset(output, 99);
            var it = D.chunks(len);
            while (it.full()) |c| c.store(dst, c.load(src));
            if (it.tail()) |t| {
                const value = t.loadOr(src, 0);
                try std.testing.expectEqual(@as(usize, 0), starts(D, value).andWith(t.active()).count());
                t.store(dst, value);
            }
            try std.testing.expectEqualSlices(u8, src, dst);
            try std.testing.expectEqual(@as(u8, 99), output[page - len - 1]);
        }
    }
    // A zero-length slice may point directly into an inaccessible page.
    try std.testing.expectEqual(@as(usize, 0), z.countIf(u8, input_mapping[0..0], starts));
    try z.map(u8, input_mapping[0..0], output_mapping[0..0], identity);
    const D = z.Block(u8, .{ .fixed = 4 });
    const invalid: D.Indices = @splat(std.math.maxInt(usize));
    const gathered: [4]u8 = D.gather(input_mapping[0..0], invalid, D.Mask.splat(false), 7);
    try std.testing.expectEqualSlices(u8, &.{ 7, 7, 7, 7 }, &gathered);
    D.scatter(output_mapping[0..0], invalid, D.Mask.splat(false), D.splat(1));
    try std.testing.expectEqual(@as(usize, 0), D.compressStore(output_mapping[0..0], D.Mask.splat(false), D.splat(1)));
}

test "compressStore preserves all 16-lane masks at an exact destination boundary" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const use_neon = comptime builtin.cpu.arch == .aarch64 and builtin.zig_backend == .stage2_llvm and
        std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 2, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(mapping.ptr, page, .{ .READ = true, .WRITE = true }));
    const bytes = mapping[0..page];
    inline for (.{ u8, i8 }) |T| {
        const D = z.Block(T, .{ .fixed = 16 });
        const input: [16]u8 = .{ 153, 1, 250, 32, 0, 255, 9, 200, 77, 8, 131, 4, 20, 35, 65, 127 };
        for (0..65_536) |bits| {
            const count: usize = @popCount(bits);
            const start = page - count;
            bytes[start - 1] = 84;
            @memset(bytes[start..], 0xa5);
            const dst = std.mem.bytesAsSlice(T, bytes[start..]);
            const mask = D.Mask.fromBits(bits);
            const value: D.V = @bitCast(input);
            const written = if (use_neon)
                D.compressStoreNeon(dst, mask, value)
            else
                D.compressStore(dst, mask, value);
            try std.testing.expectEqual(count, written);
            try std.testing.expectEqual(@as(u8, 84), bytes[start - 1]);
            var expected: [16]u8 = @splat(0);
            var i: usize = 0;
            for (input, 0..) |byte, lane| {
                if ((bits >> @intCast(lane)) & 1 == 0) continue;
                expected[i] = byte;
                i += 1;
            }
            try std.testing.expectEqualSlices(u8, expected[0..count], bytes[start..]);
            try std.testing.expectEqual(expected, @as([16]u8, @bitCast(D.compress(mask, value))));
        }
    }
}

test "AVX2 gather preserves inactive bits and never reads their addresses" {
    if (comptime (builtin.os.tag != .linux and builtin.os.tag != .macos) or
        builtin.cpu.arch != .x86_64 or builtin.zig_backend != .stage2_llvm or
        !std.Target.x86.featureSetHas(builtin.cpu.features, .avx2)) return error.SkipZigTest;

    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const live = mapping[page..][0..page];
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(live.ptr)), page, .{ .READ = true, .WRITE = true }));
    const original: []u32 = @ptrCast(@alignCast(live));
    for (original, 0..) |*word, i| word.* = @as(u32, @intCast(i)) *% 0x9e37_79b9;
    original[0] = 0x7f80_0001;
    original[original.len - 1] = 0x8000_0000;
    const fill_bits: u32 = 0x7fc0_1234;

    inline for (.{ u32, i32, f32 }) |T| {
        const src: []const T = @ptrCast(original);
        const fill: T = @bitCast(fill_bits);
        inline for (.{ 4, 8 }) |lanes| {
            const D = z.Block(T, .{ .fixed = lanes });
            for (0..(@as(usize, 1) << lanes)) |bits| {
                var offsets: [lanes]u32 = undefined;
                for (&offsets, 0..) |*offset, i| {
                    offset.* = if ((bits >> @intCast(i)) & 1 != 0)
                        @intCast(if (i == lanes - 1) original.len - 1 else i * 13)
                    else if (i % 2 == 0)
                        std.math.maxInt(u32) // One word into the preceding protected page.
                    else
                        @intCast(original.len); // First word of the following protected page.
                }
                std.mem.doNotOptimizeAway(&offsets);
                const data = if (bits == 0) src[src.len..] else src;
                const actual: [lanes]u32 = @bitCast(D.gatherAvx2(data, offsets, D.Mask.fromBits(@intCast(bits)), fill));
                for (actual, offsets, 0..) |word, offset, i| {
                    const expected = if ((bits >> @intCast(i)) & 1 != 0) original[offset] else fill_bits;
                    try std.testing.expectEqual(expected, word);
                }
            }
        }
    }
}
