const std = @import("std");
const kernels = @import("profiles");

pub fn main(init: std.process.Init) !void {
    var args = try init.minimal.args.iterateAllocator(init.gpa);
    defer args.deinit();
    _ = args.skip();
    const mode = args.next() orelse "native";
    const limited = std.mem.eql(u8, mode, "limited");
    if (!limited and !std.mem.eql(u8, mode, "native")) return error.InvalidArguments;
    const baseline = try kernels.resolve(init.io, .{});
    const host = kernels.probe(init.io);
    var bytes: [529]u8 = undefined;
    var words: [529]u64 = undefined;
    for (&bytes, &words, 0..) |*byte, *word, index| {
        byte.* = @truncate(index * 73 + 11);
        word.* = @as(u64, @intCast(index)) *% 0x9e3779b97f4a7c15;
    }
    var available: usize = 0;
    inline for (.{ kernels.Profile.x86_v2, kernels.Profile.x86_v3, kernels.Profile.x86_v4, kernels.Profile.x86_v4_vpopcntdq }) |profile| {
        const maybe_plan = kernels.resolveWith(host, .{ .require = .{ .countStarts = profile, .countBits = profile } });
        if (maybe_plan) |plan| {
            if (limited) return error.UnexpectedExtraProfile;
            available += 1;
            var inputs: usize = 0;
            for (0..8) |offset| for (0..514) |length| {
                const text = bytes[offset..][0..length];
                const bits = words[offset..][0..length];
                var expected_starts: usize = 0;
                var expected_bits: u64 = 0;
                for (text) |value| expected_starts += @intFromBool(value & 0xc0 != 0x80);
                for (bits) |value| expected_bits += @popCount(value);
                if (plan.countStarts(text) != expected_starts or baseline.countStarts(text) != expected_starts) return error.WrongCount;
                if (plan.countBits(bits) != expected_bits or baseline.countBits(bits) != expected_bits) return error.WrongPopcount;
                if (baseline.explain(.countStarts, length).selected != .base or baseline.explain(.countBits, length).selected != .base) return error.UnplannedPromotion;
                inputs += 1;
            };
            const before = kernels.observed(.countBits, profile);
            _ = plan.countBits(words[0..513]);
            if (kernels.observed(.countBits, profile) != before + 1) return error.WrongObservedEntry;
            const report = plan.explain(.countBits, 513);
            if (report.selected != profile) return error.WrongProfile;
            std.debug.print("profile={s} status=passed inputs={d} mode={s} backend={s} calls=1 id={s}\n", .{ @tagName(profile), inputs, mode, report.backend, kernels.build_id });
        } else |err| {
            if (err != error.UnavailableProfile) return err;
            std.debug.print("profile={s} status=unavailable mode={s} id={s}\n", .{ @tagName(profile), mode, kernels.build_id });
        }
    }
    if (!limited and available == 0) return error.NoNativeExtraProfile;
    std.debug.print("profiles available={d} mode={s} id={s}\n", .{ available, mode, kernels.build_id });
}
