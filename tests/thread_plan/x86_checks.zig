const std = @import("std");
const builtin = @import("builtin");

pub fn expectEntry(comptime K: type, plan: K.Plan, selected: K.Profile) !void {
    var bytes: [65]u8 = @splat(0x80);
    @memset(bytes[0..21], 0xc1);
    @memset(bytes[23..44], 0x42);
    const base_before = K.observed(.countStarts, .base);
    const extra_before = K.observed(.countStarts, .x86_v2);
    if (plan.explain(.countStarts, bytes.len).selected != selected or plan.countStarts(&bytes) != 42)
        return error.WrongTopologyResult;
    if (K.observed(.countStarts, .base) != base_before + @intFromBool(selected == .base) or
        K.observed(.countStarts, .x86_v2) != extra_before + @intFromBool(selected == .x86_v2))
        return error.WrongTopologyEntry;
}

pub fn expectFloor(host: anytype) !void {
    const facts = host._evidence;
    if (facts.scope != .unknown or facts.source != .baseline or facts.failure == null or
        !std.mem.eql(usize, &facts.yes.ints, &builtin.cpu.features.ints) or
        !std.mem.eql(usize, &facts.known.ints, &builtin.cpu.features.ints) or
        facts.xsave != .unknown or facts.avx != .unknown or facts.avx512 != .unknown)
        return error.PartialCpuFactsEscaped;
}

pub fn expectUnavailable(comptime K: type, host: K.Host) !void {
    if (K.resolveWith(host, .{ .require = .{ .countStarts = .x86_v2 } })) |_| {
        return error.UnavailableCpuProfileAccepted;
    } else |err| {
        if (err != error.UnavailableProfile) return err;
    }
}
