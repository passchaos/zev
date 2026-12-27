const std = @import("std");
const builtin = @import("builtin");
const sample = @import("interleaved_examples");

test "layout consumer RGB exact in-place and partial frames" {
    for (0..135) |frames| {
        var source: [412]u8 = undefined;
        var output: [412]u8 = @splat(0xee);
        for (&source, 0..) |*v, i| v.* = @truncate(i * 29 + 7);
        const bytes = frames * 3;
        for (0..3) |extra| {
            const src = source[1..][0 .. bytes + extra];
            const dst = output[1..][0 .. bytes + extra];
            @memset(&output, 0xee);
            try std.testing.expectEqual(bytes, sample.swapRgb(src, dst));
            for (0..frames) |i| for (0..3) |channel| {
                try std.testing.expectEqual(src[i * 3 + 2 - channel], dst[i * 3 + channel]);
            };
            try std.testing.expectEqual(@as(u8, 0xee), output[0]);
            for (output[1 + bytes ..]) |b| try std.testing.expectEqual(@as(u8, 0xee), b);
            var inplace = source;
            const slice = inplace[1..][0 .. bytes + extra];
            try std.testing.expectEqual(bytes, sample.swapRgb(slice, slice));
            try std.testing.expectEqualSlices(u8, dst[0..bytes], slice[0..bytes]);
            try std.testing.expectEqualSlices(u8, source[1 + bytes ..], inplace[1 + bytes ..]);
        }
    }
}

test "layout consumer stereo capacity offsets and every tail" {
    var left: [140]f32 = undefined;
    var right: [140]f32 = undefined;
    for (&left, &right, 0..) |*a, *b, i| {
        a.* = @floatFromInt(i + 1);
        b.* = -@as(f32, @floatFromInt(i + 1));
    }
    for (0..135) |frames| {
        for (0..2) |extra| {
            var out: [280]f32 = @splat(999);
            const dst = out[1..][0 .. frames * 2 + extra];
            const written = sample.stereo(left[1 .. 1 + frames], right[1 .. 1 + frames], dst);
            try std.testing.expectEqual(frames * 2, written);
            for (0..frames) |i| {
                try std.testing.expectEqual(left[i + 1], dst[i * 2]);
                try std.testing.expectEqual(right[i + 1], dst[i * 2 + 1]);
            }
            try std.testing.expectEqual(@as(f32, 999), out[0]);
            for (out[1 + written ..]) |v| try std.testing.expectEqual(@as(f32, 999), v);
        }
    }
}

test "layout consumer RGBA preserves alpha and handles unequal capacity" {
    var input: [550]u8 = undefined;
    for (&input, 0..) |*v, i| v.* = @truncate(i * 43 + 17);
    for (0..135) |frames| {
        for (0..4) |extra| {
            var out: [550]u8 = @splat(0xcc);
            const written = sample.swapRgba(input[1..], out[1..][0 .. frames * 4 + extra]);
            try std.testing.expectEqual(frames * 4, written);
            for (0..frames) |i| {
                try std.testing.expectEqual(input[1 + i * 4 + 2], out[1 + i * 4]);
                try std.testing.expectEqual(input[1 + i * 4 + 1], out[1 + i * 4 + 1]);
                try std.testing.expectEqual(input[1 + i * 4], out[1 + i * 4 + 2]);
                try std.testing.expectEqual(input[1 + i * 4 + 3], out[1 + i * 4 + 3]);
            }
            try std.testing.expectEqual(@as(u8, 0xcc), out[0]);
            for (out[1 + written ..]) |v| try std.testing.expectEqual(@as(u8, 0xcc), v);
            var inplace = input;
            const slice = inplace[1..][0 .. frames * 4 + extra];
            try std.testing.expectEqual(written, sample.swapRgba(slice, slice));
            try std.testing.expectEqualSlices(u8, out[1..][0..written], slice[0..written]);
            try std.testing.expectEqualSlices(u8, input[1 + written ..], inplace[1 + written ..]);
        }
    }
}

test "layout consumers respect PROT_NONE and PROT_READ guard pages" {
    if (builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const map_a = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(map_a);
    const map_b = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(map_b);
    const map_out = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(map_out);
    const map_rwro = try std.posix.mmap(null, page * 4, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(map_rwro);

    const live_a = map_a[page..][0..page];
    const live_b = map_b[page..][0..page];
    const live_out = map_out[page..][0..page];
    const rw_ro = map_rwro[page..][0 .. 2 * page];
    if (std.posix.system.mprotect(@ptrCast(@alignCast(live_a.ptr)), page, .{ .READ = true, .WRITE = true }) != 0 or
        std.posix.system.mprotect(@ptrCast(@alignCast(live_b.ptr)), page, .{ .READ = true, .WRITE = true }) != 0 or
        std.posix.system.mprotect(@ptrCast(@alignCast(live_out.ptr)), page, .{ .READ = true, .WRITE = true }) != 0 or
        std.posix.system.mprotect(@ptrCast(@alignCast(rw_ro.ptr)), 2 * page, .{ .READ = true, .WRITE = true }) != 0)
        return error.ProtectFailed;
    @memset(rw_ro, 0xa5);
    if (std.posix.system.mprotect(@ptrCast(@alignCast(rw_ro[page..].ptr)), page, .{ .READ = true }) != 0)
        return error.ProtectFailed;

    // 1. swapRgba: leading PROT_NONE, trailing PROT_NONE (with 0..3 partial bytes), in-place, and PROT_READ roomy suffix.
    for (0..136) |frames| {
        const bytes = frames * 4;
        for (0..4) |extra| {
            const total = bytes + extra;
            for ([_]usize{ 0, page - total }) |start| {
                const src = live_a[start..][0..total];
                const dst = live_out[start..][0..total];
                for (src, 0..) |*v, i| v.* = @truncate(i * 43 + 17);
                @memset(live_out, 0xcc);
                try std.testing.expectEqual(bytes, sample.swapRgba(src, dst));
                for (0..frames) |i| {
                    try std.testing.expectEqual(src[i * 4 + 2], dst[i * 4 + 0]);
                    try std.testing.expectEqual(src[i * 4 + 1], dst[i * 4 + 1]);
                    try std.testing.expectEqual(src[i * 4 + 0], dst[i * 4 + 2]);
                    try std.testing.expectEqual(src[i * 4 + 3], dst[i * 4 + 3]);
                }
                for (dst[bytes..]) |b| try std.testing.expectEqual(@as(u8, 0xcc), b);
                if (start > 0) try std.testing.expectEqual(@as(u8, 0xcc), live_out[start - 1]);
                @memcpy(live_b[start..][0..total], src);
                try std.testing.expectEqual(bytes, sample.swapRgba(live_b[start..][0..total], live_b[start..][0..total]));
                for (dst[0..bytes], live_b[start..][0..bytes]) |x, y| try std.testing.expectEqual(x, y);
                for (src[bytes..], live_b[start + bytes ..][0..extra]) |x, y| try std.testing.expectEqual(x, y);
            }
            const ro_src = live_a[page - total .. page];
            for (ro_src, 0..) |*v, i| v.* = @truncate(i * 53 + 9);
            if (bytes > 0) @memset(rw_ro[page - bytes - 4 .. page], 0xa5);
            try std.testing.expectEqual(bytes, sample.swapRgba(ro_src, rw_ro[page - bytes .. page + 64]));
            try std.testing.expectEqual(@as(u8, 0xa5), rw_ro[page]);
        }
    }

    // 2. swapRgb: leading PROT_NONE, trailing PROT_NONE (with 0..2 partial bytes), in-place, and PROT_READ roomy suffix.
    for (0..136) |frames| {
        const bytes = frames * 3;
        for (0..3) |extra| {
            const total = bytes + extra;
            for ([_]usize{ 0, page - total }) |start| {
                const src = live_a[start..][0..total];
                const dst = live_out[start..][0..total];
                for (src, 0..) |*v, i| v.* = @truncate(i * 29 + 7);
                @memset(live_out, 0xee);
                try std.testing.expectEqual(bytes, sample.swapRgb(src, dst));
                for (0..frames) |i| {
                    try std.testing.expectEqual(src[i * 3 + 2], dst[i * 3 + 0]);
                    try std.testing.expectEqual(src[i * 3 + 1], dst[i * 3 + 1]);
                    try std.testing.expectEqual(src[i * 3 + 0], dst[i * 3 + 2]);
                }
                for (dst[bytes..]) |b| try std.testing.expectEqual(@as(u8, 0xee), b);
                if (start > 0) try std.testing.expectEqual(@as(u8, 0xee), live_out[start - 1]);
                @memcpy(live_b[start..][0..total], src);
                try std.testing.expectEqual(bytes, sample.swapRgb(live_b[start..][0..total], live_b[start..][0..total]));
                for (dst[0..bytes], live_b[start..][0..bytes]) |x, y| try std.testing.expectEqual(x, y);
                for (src[bytes..], live_b[start + bytes ..][0..extra]) |x, y| try std.testing.expectEqual(x, y);
            }
            const ro_src = live_a[page - total .. page];
            for (ro_src, 0..) |*v, i| v.* = @truncate(i * 31 + 5);
            if (bytes > 0) @memset(rw_ro[page - bytes - 3 .. page], 0xa5);
            try std.testing.expectEqual(bytes, sample.swapRgb(ro_src, rw_ro[page - bytes .. page + 64]));
            try std.testing.expectEqual(@as(u8, 0xa5), rw_ro[page]);
        }
    }

    // 3. stereo: leading PROT_NONE, trailing PROT_NONE, and PROT_READ roomy output suffix.
    const f_a: []f32 = @ptrCast(@alignCast(live_a));
    const f_b: []f32 = @ptrCast(@alignCast(live_b));
    const f_out: []f32 = @ptrCast(@alignCast(live_out));
    const f_rwro: []f32 = @ptrCast(@alignCast(rw_ro));
    const f_page = page / 4;
    for (0..70) |frames| {
        for ([_]usize{ 0, f_page - frames }) |in_start| {
            const out_start = if (in_start == 0) 0 else f_page - frames * 2;
            const l = f_a[in_start..][0..frames];
            const r = f_b[in_start..][0..frames];
            const dst = f_out[out_start..][0 .. frames * 2];
            for (0..frames) |i| {
                l[i] = @floatFromInt(i + 1);
                r[i] = -@as(f32, @floatFromInt(i + 1));
            }
            @memset(f_out, 777.0);
            try std.testing.expectEqual(frames * 2, sample.stereo(l, r, dst));
            for (0..frames) |i| {
                try std.testing.expectEqual(l[i], dst[i * 2]);
                try std.testing.expectEqual(r[i], dst[i * 2 + 1]);
            }
            if (out_start > 0) try std.testing.expectEqual(@as(f32, 777.0), f_out[out_start - 1]);
            try std.testing.expectEqual(frames * 2, sample.stereo(l, r, f_rwro[f_page - frames * 2 .. f_page + 16]));
        }
    }
}
