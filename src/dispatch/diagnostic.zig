const std = @import("std");
const m = @import("model.zig");

pub fn Explanation(comptime n: usize) type {
    return struct {
        schema: []const u8 = "zev.dispatch/1",
        kernel: []const u8,
        mode: m.Mode,
        target: []const u8,
        floor: m.Profile = .base,
        length: usize,
        manifest_id: []const u8,
        build_id: ?[]const u8 = null,
        compiled: [n + 1]m.Profile,
        reasons: [n]m.Reason,
        selected: m.Profile,
        observed: ?m.Profile = null,
        probe_source: []const u8,
        probe_failure: ?m.ProbeFailure = null,
        sve_vector_bytes: ?u16 = null,
        rvv_control: ?u8 = null,
        scope: m.Scope = .process,
        thread_owner: ?u64 = null,
        backend: []const u8 = "unknown",
        zig_version: []const u8 = @import("builtin").zig_version_string,

        pub fn write(self: @This(), writer: *std.Io.Writer) std.Io.Writer.Error!void {
            var eligible: [n + 1]m.Profile = undefined;
            var rejected: [n]struct { profile: m.Profile, reason: m.Reason } = undefined;
            eligible[0] = .base;
            var e: usize = 1;
            var r: usize = 0;
            for (self.reasons, 0..) |reason, i| {
                const id = self.compiled[i + 1];
                if (reason == .eligible) {
                    eligible[e] = id;
                    e += 1;
                } else {
                    rejected[r] = .{ .profile = id, .reason = reason };
                    r += 1;
                }
            }
            try std.json.Stringify.value(.{
                .schema = self.schema,
                .kernel = self.kernel,
                .mode = self.mode,
                .target = self.target,
                .floor = self.floor,
                .length = self.length,
                .manifest_id = self.manifest_id,
                .build_id = self.build_id,
                .compiled = self.compiled,
                .eligible = eligible[0..e],
                .rejected = rejected[0..r],
                .selected = self.selected,
                .observed = self.observed,
                .probe_source = self.probe_source,
                .probe_failure = self.probe_failure,
                .sve_vector_bytes = self.sve_vector_bytes,
                .rvv_control = self.rvv_control,
                .scope = self.scope,
                .thread_owner = self.thread_owner,
                .backend = self.backend,
                .zig_version = self.zig_version,
            }, .{}, writer);
        }
    };
}
