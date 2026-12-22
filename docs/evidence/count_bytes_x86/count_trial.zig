const std = @import("std");
const builtin = @import("builtin");
const workload = @import("count_workload");

pub const Route = enum(u8) { fixed32, zev };
pub const audit_enabled = builtin.mode == .ReleaseSafe;
pub const countIf = workload.countStarts;

pub const Counts = struct {
    calls: usize = 0,
    bytes: usize = 0,
    codepoints: usize = 0,
};

pub const Audit = struct {
    fixed32: Counts = .{},
    zev: Counts = .{},
};

var route: std.atomic.Value(Route) = .init(.fixed32);
threadlocal var stats: Audit = .{};

pub fn select(value: Route) void {
    route.store(value, .monotonic);
}

pub inline fn selected() Route {
    return route.load(.monotonic);
}

pub inline fn record(used: Route, bytes: usize, codepoints: usize) void {
    if (!audit_enabled) return;
    const dest = switch (used) {
        .fixed32 => &stats.fixed32,
        .zev => &stats.zev,
    };
    dest.calls += 1;
    dest.bytes += bytes;
    dest.codepoints += codepoints;
}

pub fn audit() Audit {
    return if (audit_enabled) stats else .{};
}
