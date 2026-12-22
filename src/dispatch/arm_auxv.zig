const std = @import("std");
const m = @import("model.zig");
const rules = @import("feature_rules.zig");

/// Validate the complete auxv record sequence before publishing any facts.
/// Missing capability tags leave those features unknown; other tags remain
/// independently usable when the sequence has a real AT_NULL terminator.
pub fn apply(bytes: []const u8, evidence: *m.Evidence) !void {
    const caps = try @import("auxv64.zig").parse(bytes);
    applyCapabilities(caps, evidence);
}

pub fn applyCapabilities(caps: @import("auxv64.zig").Capabilities, evidence: *m.Evidence) void {
    const hwcap = caps.hwcap;
    const hwcap2 = caps.hwcap2;
    for (rules.arm) |rule| {
        const bits = if (rule.aux == std.elf.AT_HWCAP) hwcap else hwcap2;
        evidence.known.removeFeature(@intFromEnum(rule.feature));
        evidence.yes.removeFeature(@intFromEnum(rule.feature));
        if (bits) |observed| {
            evidence.known.addFeature(@intFromEnum(rule.feature));
            if (rules.armBits(rule, observed)) evidence.yes.addFeature(@intFromEnum(rule.feature)) else evidence.yes.removeFeature(@intFromEnum(rule.feature));
        }
    }
    evidence.source = .hwcap;
    evidence.scope = .process;
    evidence.failure = null;
    if (hwcap == null or hwcap2 == null) evidence.failure = .{ .stage = .auxv, .reason = .incomplete_data };
}
