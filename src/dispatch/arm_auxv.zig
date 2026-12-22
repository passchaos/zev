const std = @import("std");
const m = @import("model.zig");
const rules = @import("feature_rules.zig");

/// Validate the complete auxv record sequence before publishing any facts.
/// Missing capability tags leave those features unknown; other tags remain
/// independently usable when the sequence has a real AT_NULL terminator.
pub fn apply(bytes: []const u8, evidence: *m.Evidence) !void {
    if (bytes.len == 0) return error.IncompleteAuxv;
    if (bytes.len % 16 != 0) return error.InvalidAuxv;
    var hwcap: ?u64 = null;
    var hwcap2: ?u64 = null;
    var terminated = false;
    var i: usize = 0;
    while (i < bytes.len) : (i += 16) {
        const tag = std.mem.readInt(u64, bytes[i..][0..8], .little);
        const bits = std.mem.readInt(u64, bytes[i + 8 ..][0..8], .little);
        if (tag == std.elf.AT_NULL) {
            terminated = true;
            break;
        }
        if (tag == std.elf.AT_HWCAP) {
            if (hwcap != null) return error.InvalidAuxv;
            hwcap = bits;
        } else if (tag == std.elf.AT_HWCAP2) {
            if (hwcap2 != null) return error.InvalidAuxv;
            hwcap2 = bits;
        }
    }
    if (!terminated) return error.IncompleteAuxv;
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
