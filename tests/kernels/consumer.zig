const std = @import("std");
const text = @import("text");
const builtin = @import("builtin");

test "generated named methods preserve public slices and scalars" {
    const plan = try text.resolve(std.testing.io, .{});
    try std.testing.expectEqual(@as(usize, 64), text.build_id.len);
    try std.testing.expectEqualStrings(text.build_id, plan.explain(.countStarts, 0).build_id.?);
    try std.testing.expectEqualStrings("base", text.object_ids[0].profile);
    for (text.object_ids) |object| try std.testing.expectEqual(@as(usize, 64), object.sha256.len);
    var input: [193]u8 = undefined;
    for (&input, 0..) |*p, i| p.* = @truncate(i * 37);
    for (0..64) |offset| for (0..130) |len| {
        const src = input[offset..][0..len];
        var expected: usize = 0;
        for (src) |v| expected += @intFromBool(v < 128 or v >= 192);
        try std.testing.expectEqual(expected, plan.countStarts(src));
        try std.testing.expectEqual(expected, text.direct.countStarts(src));
    };
    try std.testing.expectEqual(@as(usize, 42), plan.empty());
    try std.testing.expectEqual(@as(isize, 123), plan.size(123));
    var output: [7]u16 = undefined;
    plan.fill(&output, 19);
    for (output) |v| try std.testing.expectEqual(@as(u16, 19), v);
    var bytes = [_]u8{ 1, 127, 255, 1, 100, 255, 2 };
    const other = [_]u8{ 2, 128, 1, 255, 200, 255, 7 };
    try std.testing.expectEqual(@as(usize, 7), plan.satAdd(&bytes, &other, &bytes));
    try std.testing.expectEqualSlices(u8, &.{ 3, 255, 255, 255, 255, 255, 9 }, &bytes);
    var copied: [7]u8 = undefined;
    try std.testing.expectEqual(@as(usize, 7), plan.copyNoAlias(&bytes, &copied));
    try std.testing.expectEqualSlices(u8, &bytes, &copied);
    try std.testing.expectEqual(text.Profile.base, plan.explain(.countStarts, 0).selected);
}

test "runtime plan copy length routes deny and explicit requirement" {
    if (comptime text.Manifest.mode != .runtime) return error.SkipZigTest;
    const available = try text.resolve(std.testing.io, .{ .pick = .available });
    var copy = available;
    const input: [128]u8 = @splat(1);
    const selected = copy.explain(.countStarts, 128).selected;
    const before = text.observed(.countStarts, selected);
    try std.testing.expectEqual(@as(usize, 128), copy.countStarts(&input));
    try std.testing.expectEqual(before + 1, text.observed(.countStarts, selected));
    const id: text.Profile = if (builtin.cpu.arch == .aarch64) .arm_i8mm else .x86_v3;
    const report = available.explain(.countStarts, 128);
    if (report.selected == id) {
        const forced = try text.resolve(std.testing.io, .{ .require = .{ .countStarts = id } });
        try std.testing.expectEqual(id, forced.explain(.countStarts, 128).selected);
        try std.testing.expectEqual(@as(usize, 128), forced.countStarts(&input));
    }
    const denied = try text.resolve(std.testing.io, .{ .pick = .available, .deny = std.EnumSet(text.Profile).initOne(id) });
    try std.testing.expectEqual(text.Profile.base, denied.explain(.countStarts, 128).selected);
    try std.testing.expectError(error.UnavailableProfile, text.resolve(std.testing.io, .{ .require = .{ .countStarts = id }, .deny = std.EnumSet(text.Profile).initOne(id) }));
    var json: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer json.deinit();
    try report.write(&json.writer);
    try std.testing.expect(std.mem.indexOf(u8, json.written(), "zev.dispatch/1") != null);
    try std.testing.expect(std.mem.indexOf(u8, json.written(), "\"eligible\":[\"base\"") != null);
}

test "generated specialized entry keeps its minimum under every policy" {
    const input: [513]u8 = @splat(1);
    const planned = try text.resolve(std.testing.io, .{});
    const available = try text.resolve(std.testing.io, .{ .pick = .available });
    for ([_]usize{ 0, 127, 128, 129, 511, 512, 513 }) |len| {
        try std.testing.expectEqual(len, planned.restrictedCount(input[0..len]));
        try std.testing.expectEqual(len, available.restrictedCount(input[0..len]));
        if (len < 128) try std.testing.expectEqual(text.Profile.base, available.explain(.restrictedCount, len).selected);
        if (len < 512) try std.testing.expectEqual(text.Profile.base, planned.explain(.restrictedCount, len).selected);
    }
    if (comptime text.Manifest.mode == .runtime) {
        const id = available.explain(.restrictedCount, input.len).selected;
        if (id != .base) {
            const forced = try text.resolve(std.testing.io, .{ .require = .{ .restrictedCount = id } });
            try std.testing.expectEqual(text.Profile.base, forced.explain(.restrictedCount, 127).selected);
            try std.testing.expectEqual(@as(usize, 127), forced.restrictedCount(input[0..127]));
            const before = text.observed(.restrictedCount, id);
            try std.testing.expectEqual(@as(usize, 128), forced.restrictedCount(input[0..128]));
            try std.testing.expectEqual(before + 1, text.observed(.restrictedCount, id));
        }
    }
}
