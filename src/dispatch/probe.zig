const std = @import("std");
const builtin = @import("builtin");
const m = @import("model.zig");
const rules = @import("feature_rules.zig");

/// A distinct, sealed snapshot type. Pure selector fixtures use Evidence instead.
/// Internal fields are storage, not a public construction API.
pub const Host = struct { _evidence: m.Evidence, _seal: u64 };
pub const thread = @import("thread_identity.zig");
pub const ThreadHost = struct { _evidence: m.Evidence, _owner: thread.Key, _seal: u64 };
const witness: u8 = 0;

fn seal(e: m.Evidence) u64 {
    var hash = std.hash.Wyhash.init(@intFromPtr(&witness));
    for (e.yes.ints) |word| hash.update(std.mem.asBytes(&word));
    for (e.known.ints) |word| hash.update(std.mem.asBytes(&word));
    const fields = [_]u64{ @intFromEnum(e.arch), @intFromEnum(e.os), @intFromEnum(e.abi), @intFromEnum(e.xsave), @intFromEnum(e.avx), @intFromEnum(e.avx512), @intFromEnum(e.sve), e.sve_vector_bytes orelse 0, @intFromEnum(e.rvv), @intFromBool(e.rvv_control != null), e.rvv_control orelse 0, @intFromEnum(e.scope), @intFromEnum(e.source), @intFromBool(e.failure != null), if (e.failure) |failure| @intFromEnum(failure.stage) else 0, if (e.failure) |failure| @intFromEnum(failure.reason) else 0 };
    hash.update(std.mem.asBytes(&fields));
    return hash.final();
}

pub fn inspect(host: Host) error{InvalidHost}!m.Evidence {
    if (host._seal != seal(host._evidence)) return error.InvalidHost;
    return host._evidence;
}

fn threadSeal(evidence: m.Evidence, owner: thread.Key) u64 {
    var hash = std.hash.Wyhash.init(seal(evidence));
    const fields = [_]u64{ owner.id, owner.native, @intFromPtr(&witness) };
    hash.update(std.mem.asBytes(&fields));
    return hash.final();
}

pub fn inspectThread(host: ThreadHost) error{ InvalidHost, WrongThread }!m.Evidence {
    if (host._seal != threadSeal(host._evidence, host._owner)) return error.InvalidHost;
    try host._owner.checkCold();
    return host._evidence;
}

pub fn probeThread(io: std.Io) ThreadHost {
    var owner = thread.capture();
    var evidence = if (comptime builtin.cpu.arch == .riscv64 and builtin.os.tag == .linux) riscvThread(io) else probe(io)._evidence;
    if (owner.checkCold()) |_| {
        if (evidence.scope == .process) evidence.scope = .thread;
    } else |_| {
        // A supplied I/O implementation can migrate a suspended operation.
        // Bind fallback to the finishing thread and reject the stale facts.
        owner = thread.capture();
        evidence.scope = .unknown;
        evidence.sve = .unknown;
        evidence.sve_vector_bytes = null;
        evidence.rvv = .unknown;
        evidence.rvv_control = null;
        evidence.failure = .{ .stage = .thread_scope, .reason = .scope_changed };
    }
    return .{ ._evidence = evidence, ._owner = owner, ._seal = threadSeal(evidence, owner) };
}

fn riscvThread(io: std.Io) m.Evidence {
    const observed = @import("rvv_state.zig").probe(io);
    var e: m.Evidence = .{ .arch = builtin.cpu.arch, .os = builtin.os.tag, .abi = builtin.abi, .yes = builtin.cpu.features, .known = builtin.cpu.features, .scope = .thread, .rvv = observed.permission };
    const vector = @import("rvv_features.zig").standard;
    if (observed.isa != .unknown) e.known.addFeatureSet(vector);
    if (observed.isa == .yes) e.yes.addFeatureSet(vector) else e.yes.removeFeatureSet(vector);
    e.yes.addFeatureSet(builtin.cpu.features);
    if (observed.control) |control| e.rvv_control = @as(u8, @intFromEnum(control.current)) | (@as(u8, @intFromEnum(control.next)) << 2) | (if (control.inherit) @as(u8, 16) else 0);
    e.source = switch (observed.isa_source) {
        .hwprobe => .hwprobe,
        .hwcap => .hwcap,
        .unknown => .baseline,
    };
    e.failure = if (observed.isa == .unknown) observed.hwprobe_failure orelse observed.auxv_failure else observed.state_failure orelse observed.auxv_failure;
    return e;
}

fn sysctlTruth(property: [:0]const u8) m.Truth {
    var value: c_int = 0;
    var len: usize = @sizeOf(c_int);
    if (std.posix.system.sysctlbyname(property, &value, &len, null, 0) != 0 or len != @sizeOf(c_int)) return .unknown;
    return if (value == 0) .no else .yes;
}

pub fn probe(io: std.Io) Host {
    var e: m.Evidence = .{ .arch = builtin.cpu.arch, .os = builtin.os.tag, .abi = builtin.abi, .yes = builtin.cpu.features, .known = builtin.cpu.features };
    if (comptime builtin.cpu.arch == .x86_64 and builtin.os.tag == .linux) {
        @import("x86_probe.zig").probe(io, &e);
    } else if (comptime builtin.cpu.arch == .aarch64 and builtin.os.tag == .macos) {
        for (rules.arm) |rule| {
            const property = rule.sysctl orelse continue;
            const first = sysctlTruth(property);
            const observed = if (rule.extra_sysctl) |extra_property| rules.conjunction(first, sysctlTruth(extra_property)) else first;
            if (observed == .unknown and e.failure == null) e.failure = .{ .stage = .sysctl, .reason = .capability_unknown };
            if (observed != .unknown) {
                e.known.addFeature(@intFromEnum(rule.feature));
                if (observed == .yes) e.yes.addFeature(@intFromEnum(rule.feature));
            }
        }
        e.scope = .process;
        e.source = .sysctl;
    } else if (comptime builtin.cpu.arch == .aarch64 and builtin.os.tag == .linux) {
        const caps = @import("auxv64.zig").read(io) catch |err| {
            e.failure = @import("auxv64.zig").failure(err);
            return .{ ._evidence = e, ._seal = seal(e) };
        };
        @import("arm_auxv.zig").applyCapabilities(caps, &e);
        if (e.scope == .process) @import("sve_state.zig").probe(&e);
    } else {
        e.failure = .{ .stage = .platform, .reason = .unsupported_platform };
    }
    // The compiled floor is a deployment promise, independent of probe success.
    e.yes.addFeatureSet(builtin.cpu.features);
    e.known.addFeatureSet(builtin.cpu.features);
    return .{ ._evidence = e, ._seal = seal(e) };
}
