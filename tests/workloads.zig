const std = @import("std");
const w = @import("workloads");
const shared = @import("shared");

fn countReference(bytes: []const u8) usize {
    var result: usize = 0;
    for (bytes) |byte| result += @intFromBool(byte & 0xc0 != 0x80);
    return result;
}

test "ICUZ starts count preserves invalid bytes and every offset and tail" {
    const plan = try w.resolve(std.testing.io, .{ .pick = .available });
    var input: [193]u8 = undefined;
    for (&input, 0..) |*p, i| p.* = @truncate(i * 37);
    for (0..64) |offset| for (0..130) |len| {
        const bytes = input[offset..][0..len];
        try std.testing.expectEqual(countReference(bytes), plan.countStarts(bytes));
        try std.testing.expectEqual(countReference(bytes), w.direct.countStarts(bytes));
    };
    try std.testing.expectEqual(@as(usize, 11), plan.countStarts("Zig 和 SIMD🚀"));
    const selected = plan.explain(.countStarts, 129).selected;
    const before = w.observed(.countStarts, selected);
    _ = plan.countStarts(input[0..129]);
    try std.testing.expectEqual(before + 1, w.observed(.countStarts, selected));
}

test "Vort IEEE and Castagnoli CRCs remain separate and incremental on every tail" {
    const planned = try w.resolve(std.testing.io, .{});
    const plan = try w.resolve(std.testing.io, .{ .pick = .available });
    try std.testing.expectEqual(@as(u32, 0xcbf43926), plan.ieee(0, "123456789"));
    try std.testing.expectEqual(@as(u32, 0xe3069283), plan.castagnoli(0, "123456789"));
    var input: [577]u8 = undefined;
    for (&input, 0..) |*p, i| p.* = @truncate(i * 73 + 11);
    for (0..16) |offset| for (0..514) |len| {
        const bytes = input[offset..][0..len];
        const ieee = std.hash.crc.Crc32IsoHdlc.hash(bytes);
        const castagnoli = std.hash.crc.Crc32Iscsi.hash(bytes);
        try std.testing.expectEqual(ieee, plan.ieee(0, bytes));
        try std.testing.expectEqual(castagnoli, plan.castagnoli(0, bytes));
        try std.testing.expectEqual(ieee, planned.ieee(0, bytes));
        try std.testing.expectEqual(castagnoli, planned.castagnoli(0, bytes));
        const split = len / 2;
        try std.testing.expectEqual(ieee, plan.ieee(plan.ieee(0, bytes[0..split]), bytes[split..]));
        try std.testing.expectEqual(castagnoli, plan.castagnoli(plan.castagnoli(0, bytes[0..split]), bytes[split..]));
        if (len < 128) try std.testing.expectEqual(w.Profile.base, plan.explain(.ieee, len).selected);
    };
    inline for (.{ .ieee, .castagnoli }) |kernel| {
        const selected = plan.explain(kernel, 129).selected;
        const before = w.observed(kernel, selected);
        _ = if (kernel == .ieee) plan.ieee(0, input[0..129]) else plan.castagnoli(0, input[0..129]);
        try std.testing.expectEqual(before + 1, w.observed(kernel, selected));
    }
    inline for (.{ w.Profile.x86_pclmul, w.Profile.arm_pmull }) |profile| {
        if (plan.explain(.ieee, 129).selected == profile) {
            const forced = try w.resolve(std.testing.io, .{ .require = .{ .ieee = profile } });
            for ([_]usize{ 0, 127, 128, 129, 511, 512, 513 }) |len| {
                try std.testing.expectEqual(std.hash.crc.Crc32IsoHdlc.hash(input[0..len]), forced.ieee(0, input[0..len]));
                try std.testing.expectEqual(if (len < 128) w.Profile.base else profile, forced.explain(.ieee, len).selected);
            }
        } else {
            try std.testing.expectError(error.UnavailableProfile, w.resolve(std.testing.io, .{ .require = .{ .ieee = profile } }));
        }
    }
    const denied = try w.resolve(std.testing.io, .{ .pick = .available, .deny = std.EnumSet(w.Profile).initFull() });
    try std.testing.expectEqual(w.Profile.base, denied.explain(.ieee, 513).selected);
    try std.testing.expectEqual(std.hash.crc.Crc32IsoHdlc.hash(input[0..513]), denied.ieee(0, input[0..513]));
    inline for (.{ w.Profile.x86_pclmul, w.Profile.x86_sse42, w.Profile.arm_pmull, w.Profile.arm_crc32 }) |profile| {
        if (w.resolve(std.testing.io, .{ .require = .{ .castagnoli = profile } })) |forced| {
            for ([_]usize{ 0, 1, 7, 8, 127, 128, 129, 511, 512, 513 }) |len| {
                try std.testing.expectEqual(std.hash.crc.Crc32Iscsi.hash(input[0..len]), forced.castagnoli(0, input[0..len]));
                const minimum: usize = if (profile == .x86_pclmul or profile == .arm_pmull) 128 else 0;
                try std.testing.expectEqual(if (len < minimum) w.Profile.base else profile, forced.explain(.castagnoli, len).selected);
            }
        } else |err| try std.testing.expectEqual(error.UnavailableProfile, err);
    }
}

fn lexicalReference(weights: []const u16, tokens: []const u32, width: usize, output: []f32) void {
    @setFloatMode(.strict);
    for (0..width) |column| {
        var total: f64 = 0;
        for (tokens) |token| {
            const bits: u32 = @as(u32, weights[@as(usize, token) * width + column]) << 16;
            total += @as(f32, @bitCast(bits));
        }
        const mean: f32 = @floatCast(total / @as(f64, @floatFromInt(tokens.len)));
        const bits: u32 = @bitCast(mean);
        output[column] = @bitCast((bits +% 0x7fff +% ((bits >> 16) & 1)) & 0xffff0000);
    }
}

test "Hetu ordered f64 means preserve cancellation BF16 rounding and tail columns" {
    const plan = try w.resolve(std.testing.io, .{ .pick = .available });
    var weights: [3 * 65 + 3]u16 = undefined;
    const tokens = [_]u32{ 0, 1, 2 };
    const sentinel: f32 = @bitCast(@as(u32, 0x7fc12345));
    for (1..66) |width| for (0..4) |offset| {
        const rows = weights[offset..][0 .. 3 * width];
        for (0..3) |row| for (0..width) |column| {
            rows[row * width + column] = if (row == 0) (if (column < 4) @as(u16, 0x4f80) else 0x5d80) else if (row == 2) (if (column < 4) @as(u16, 0xcf80) else 0xdd80) else if (column % 2 == 0) 0x3f80 else 0xbf80;
        };
        var expected: [65]f32 = undefined;
        lexicalReference(rows, &tokens, width, &expected);
        var actual: [67]f32 = @splat(sentinel);
        try std.testing.expectEqual(width, plan.lexicalMeans(rows, &tokens, width, actual[1..]));
        try std.testing.expectEqualSlices(u32, std.mem.bytesAsSlice(u32, std.mem.sliceAsBytes(expected[0..width])), std.mem.bytesAsSlice(u32, std.mem.sliceAsBytes(actual[1..][0..width])));
        try std.testing.expectEqual(@as(u32, @bitCast(sentinel)), @as(u32, @bitCast(actual[0])));
        try std.testing.expectEqual(@as(u32, @bitCast(sentinel)), @as(u32, @bitCast(actual[width + 1])));
        @memset(&actual, sentinel);
        try std.testing.expectEqual(width, plan.lexical8(rows, &tokens, width, actual[1..]));
        for (expected[0..width], actual[1..][0..width]) |a, b| try std.testing.expectEqual(@as(u32, @bitCast(a)), @as(u32, @bitCast(b)));
        try std.testing.expectEqual(@as(u32, @bitCast(sentinel)), @as(u32, @bitCast(actual[width + 1])));
    };
}

test "Hetu lexical geometry failures leave the output untouched" {
    const plan = try w.resolve(std.testing.io, .{});
    var output = [_]f32{ 7, 7, 7 };
    try std.testing.expectEqual(@as(usize, 0), plan.lexicalMeans(&.{ 0x3f80, 0x4000 }, &.{1}, 2, &output));
    try std.testing.expectEqual(@as(usize, 0), plan.lexicalMeans(&.{ 0x3f80, 0x4000 }, &.{0}, 3, &output));
    try std.testing.expectEqual(@as(usize, 0), plan.lexicalMeans(&.{ 0x3f80, 0x4000 }, &.{0}, 2, output[0..1]));
    try std.testing.expectEqual(@as(usize, 0), plan.lexicalMeans(&.{ 0x3f80, 0x4000 }, &.{}, 2, &output));
    try std.testing.expectEqualSlices(f32, &.{ 7, 7, 7 }, &output);
}

test "Hetu lexical BF16 means preserve rounding signed zero and nonfinite results" {
    const plan = try w.resolve(std.testing.io, .{ .pick = .available });
    const patterns = [_]u16{ 0, 0x8000, 1, 0x8001, 0x3f80, 0x3f81, 0x3f82, 0x7f80, 0xff80, 0x7fc1 };
    var weights: [3 * 9]u16 = undefined;
    for (patterns) |pattern| {
        for (&weights, 0..) |*value, index| value.* = if (index < 9) pattern else if (index < 18) 0x3f80 else pattern;
        var expected: [9]f32 = undefined;
        var actual: [9]f32 = undefined;
        lexicalReference(&weights, &.{ 0, 1, 2 }, 9, &expected);
        try std.testing.expectEqual(@as(usize, 9), plan.lexicalMeans(&weights, &.{ 0, 1, 2 }, 9, &actual));
        for (expected, actual) |a, b| try std.testing.expectEqual(@as(u32, @bitCast(a)), @as(u32, @bitCast(b)));
        try std.testing.expectEqual(@as(usize, 9), plan.lexical8(&weights, &.{ 0, 1, 2 }, 9, &actual));
        for (expected, actual) |a, b| try std.testing.expectEqual(@as(u32, @bitCast(a)), @as(u32, @bitCast(b)));
    }
}

test "Hetu lexical eight-lane entry matches lexicalMeans on non-finite rows and every tail" {
    const plan = try w.resolve(std.testing.io, .{ .pick = .available });
    // Alternating +inf / -inf over width=1, 7 tokens: the exact divergence case.
    const inf_rows = [_]u16{ 0x7f80, 0xff80, 0x7f80, 0xff80, 0x7f80, 0xff80, 0x7f80 };
    const inf_ids = [_]u32{ 0, 1, 2, 3, 4, 5, 6 };
    var means_out: [1]f32 = @splat(7);
    var fixed_out: [1]f32 = @splat(7);
    try std.testing.expectEqual(@as(usize, 1), plan.lexicalMeans(&inf_rows, &inf_ids, 1, &means_out));
    try std.testing.expectEqual(@as(usize, 1), plan.lexical8(&inf_rows, &inf_ids, 1, &fixed_out));
    try std.testing.expectEqual(@as(u32, @bitCast(means_out[0])), @as(u32, @bitCast(fixed_out[0])));

    // Replay corpus pattern 3 across widths 1..34, including wide dispatch >= 32.
    var words: [37 * 34]u16 = undefined;
    var tokens: [31]u32 = undefined;
    const pat = [_]u16{ 0x7f80, 0xff80, 0x7fc1, 0x3f80 };
    for (&tokens, 0..) |*tok, i| tok.* = @intCast((i * 13 + 7) % 37);
    for ([_]usize{ 1, 2, 7, 8, 9, 16, 31, 32, 33, 34 }) |width| {
        const rows = words[0 .. 37 * width];
        for (rows, 0..) |*word, i| word.* = pat[i % pat.len];
        for ([_]usize{ 1, 3, 7, 17, 31 }) |count| {
            var a: [34]f32 = @splat(7);
            var b: [34]f32 = @splat(7);
            try std.testing.expectEqual(width, plan.lexicalMeans(rows, tokens[0..count], width, a[0..width]));
            try std.testing.expectEqual(width, plan.lexical8(rows, tokens[0..count], width, b[0..width]));
            for (a[0..width], b[0..width]) |x, y| {
                try std.testing.expectEqual(@as(u32, @bitCast(x)), @as(u32, @bitCast(y)));
            }
        }
    }
}

fn sharedWorker(plan: *const shared.Plan, bytes: []const u8, result: *usize) void {
    result.* = 0;
    for (0..2048) |_| result.* += plan.countStarts(bytes);
}

test "resolved immutable plans can be shared by four threads" {
    if (@import("builtin").single_threaded) return error.SkipZigTest;
    const plan = try shared.resolve(std.testing.io, .{ .pick = .available });
    const bytes: [128]u8 = @splat(1);
    var results: [4]usize = undefined;
    var threads: [4]std.Thread = undefined;
    var started: usize = 0;
    errdefer for (threads[0..started]) |thread| thread.join();
    for (&threads, 0..) |*thread, index| {
        thread.* = try std.Thread.spawn(.{}, sharedWorker, .{ &plan, &bytes, &results[index] });
        started += 1;
    }
    for (threads) |thread| thread.join();
    for (results) |result| try std.testing.expectEqual(@as(usize, 2048 * 128), result);
}
