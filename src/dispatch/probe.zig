const std = @import("std");
const builtin = @import("builtin");
const m = @import("model.zig");
const rules = @import("feature_rules.zig");

/// A distinct, sealed snapshot type. Pure selector fixtures use Evidence instead.
/// Internal fields are storage, not a public construction API.
pub const Host = struct { _evidence: m.Evidence, _seal: u64 };
const witness: u8 = 0;

fn seal(e: m.Evidence) u64 {
    var hash = std.hash.Wyhash.init(@intFromPtr(&witness));
    for (e.yes.ints) |word| hash.update(std.mem.asBytes(&word));
    for (e.known.ints) |word| hash.update(std.mem.asBytes(&word));
    const fields = [_]u64{ @intFromEnum(e.arch), @intFromEnum(e.os), @intFromEnum(e.abi), @intFromEnum(e.xsave), @intFromEnum(e.avx), @intFromEnum(e.avx512), @intFromEnum(e.sve), e.sve_vector_bytes orelse 0, @intFromEnum(e.scope), @intFromEnum(e.source), @intFromBool(e.failure != null), if (e.failure) |failure| @intFromEnum(failure.stage) else 0, if (e.failure) |failure| @intFromEnum(failure.reason) else 0 };
    hash.update(std.mem.asBytes(&fields));
    return hash.final();
}

pub fn inspect(host: Host) error{InvalidHost}!m.Evidence {
    if (host._seal != seal(host._evidence)) return error.InvalidHost;
    return host._evidence;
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
        const file = std.Io.Dir.cwd().openFile(io, "/proc/self/auxv", .{}) catch {
            e.failure = .{ .stage = .auxv, .reason = .open_failed };
            return .{ ._evidence = e, ._seal = seal(e) };
        };
        defer file.close(io);
        var buffer: [4096]u8 = undefined;
        var reader = file.reader(io, &buffer);
        var bytes: [4096]u8 = undefined;
        const len = reader.interface.readSliceShort(&bytes) catch {
            e.failure = .{ .stage = .auxv, .reason = .read_failed };
            return .{ ._evidence = e, ._seal = seal(e) };
        };
        if (len == bytes.len) {
            e.failure = .{ .stage = .auxv, .reason = .incomplete_data };
            return .{ ._evidence = e, ._seal = seal(e) };
        }
        @import("arm_auxv.zig").apply(bytes[0..len], &e) catch |err| {
            e.failure = .{ .stage = .auxv, .reason = if (err == error.IncompleteAuxv) .incomplete_data else .invalid_data };
        };
        if (e.scope == .process) @import("sve_state.zig").probe(&e);
    } else {
        e.failure = .{ .stage = .platform, .reason = .unsupported_platform };
    }
    // The compiled floor is a deployment promise, independent of probe success.
    e.yes.addFeatureSet(builtin.cpu.features);
    e.known.addFeatureSet(builtin.cpu.features);
    return .{ ._evidence = e, ._seal = seal(e) };
}
