const std = @import("std");
const m = @import("model.zig");

/// The current thread's VL is diagnostic data, never a guessed Block width.
pub fn vectorBytes(result: usize) ?u16 {
    const allowed: usize = std.os.linux.PR.SVE_VL_LEN_MASK | std.os.linux.PR.SVE_VL_INHERIT;
    if (result & ~allowed != 0) return null;
    const bytes = result & std.os.linux.PR.SVE_VL_LEN_MASK;
    if (bytes < 16 or bytes > 256 or bytes % 16 != 0) return null;
    return @intCast(bytes);
}

pub fn probe(evidence: *m.Evidence) void {
    const bit = @intFromEnum(std.Target.aarch64.Feature.sve);
    if (!evidence.known.isEnabled(bit)) return;
    if (!evidence.yes.isEnabled(bit)) {
        evidence.sve = .no;
        return;
    }
    const result = std.os.linux.prctl(@intFromEnum(std.os.linux.PR.SVE_GET_VL), 0, 0, 0, 0);
    if (result > std.math.maxInt(isize)) {
        if (evidence.failure == null) evidence.failure = .{ .stage = .sve_state, .reason = .capability_unknown };
        return;
    }
    if (vectorBytes(result)) |bytes| {
        evidence.sve = .yes;
        evidence.sve_vector_bytes = bytes;
    } else {
        evidence.sve = .no;
        if (evidence.failure == null) evidence.failure = .{ .stage = .sve_state, .reason = .invalid_data };
    }
}
