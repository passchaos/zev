const std = @import("std");
const w = @import("workloads");

pub fn main(init: std.process.Init) !void {
    var args = try init.minimal.args.iterateAllocator(init.gpa);
    defer args.deinit();
    _ = args.skip();
    const mode = args.next() orelse "native";
    const limited = std.mem.eql(u8, mode, "limited");
    if (!limited and !std.mem.eql(u8, mode, "native")) return error.InvalidArguments;
    const available = try w.resolve(init.io, .{ .pick = .available });
    const baseline = try w.resolve(init.io, .{ .deny = std.EnumSet(w.Profile).initFull() });
    var bytes: [641]u8 = undefined;
    for (&bytes, 0..) |*byte, i| byte.* = @truncate(i * 73 + 11);
    var count: usize = 0;
    for (0..16) |offset| for (0..514) |length| {
        const input = bytes[offset..][0..length];
        var starts: usize = 0;
        for (input) |byte| starts += @intFromBool(byte & 0xc0 != 0x80);
        const ieee = std.hash.crc.Crc32IsoHdlc.hash(input);
        const castagnoli = std.hash.crc.Crc32Iscsi.hash(input);
        if (available.countStarts(input) != starts or baseline.countStarts(input) != starts or available.ieee(0, input) != ieee or baseline.ieee(0, input) != ieee or available.castagnoli(0, input) != castagnoli or baseline.castagnoli(0, input) != castagnoli) return error.IncorrectWorkload;
        const split = input.len / 2;
        if (available.ieee(available.ieee(0, input[0..split]), input[split..]) != ieee or available.castagnoli(available.castagnoli(0, input[0..split]), input[split..]) != castagnoli) return error.IncorrectIncremental;
        if (length < 128 and available.explain(.ieee, length).selected != .base) return error.UnsafeShortRoute;
        count += 1;
    };
    var extras: usize = 0;
    inline for (.{ w.Kernel.countStarts, w.Kernel.ieee, w.Kernel.castagnoli }) |kernel| {
        const report = available.explain(kernel, 513);
        const before = w.observed(kernel, report.selected);
        _ = switch (kernel) {
            .countStarts => available.countStarts(bytes[0..513]),
            .ieee => available.ieee(0, bytes[0..513]),
            .castagnoli => available.castagnoli(0, bytes[0..513]),
        };
        if (w.observed(kernel, report.selected) != before + 1) return error.IncorrectObservedEntry;
        if (report.selected != .base) extras += 1;
        if (limited and report.selected != .base) return error.UnexpectedExtraProfile;
        std.debug.print("restricted kernel={s} mode={s} selected={s} calls=1 source={s}\n", .{ @tagName(kernel), mode, @tagName(report.selected), report.probe_source });
    }
    if (limited) {
        if (w.resolve(init.io, .{ .require = .{ .countStarts = .x86_v3 } })) |_| return error.UnexpectedRequiredProfile else |err| if (err != error.UnavailableProfile) return err;
        if (w.resolve(init.io, .{ .require = .{ .ieee = .x86_vpclmul } })) |_| return error.UnexpectedRequiredProfile else |err| if (err != error.UnavailableProfile) return err;
        if (w.resolve(init.io, .{ .require = .{ .ieee = .x86_pclmul } })) |_| return error.UnexpectedRequiredProfile else |err| if (err != error.UnavailableProfile) return err;
        if (w.resolve(init.io, .{ .require = .{ .castagnoli = .x86_sse42 } })) |_| return error.UnexpectedRequiredProfile else |err| if (err != error.UnavailableProfile) return err;
    } else if (extras == 0) return error.NoNativeExtraProfile;
    std.debug.print("restricted inputs={d} mode={s} extras={d} id={s}\n", .{ count, mode, extras, w.build_id });
}
