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
    const fields = [_]u64{ @intFromEnum(e.arch), @intFromEnum(e.os), @intFromEnum(e.abi), @intFromEnum(e.xsave), @intFromEnum(e.avx), @intFromEnum(e.avx512), @intFromEnum(e.scope), @intFromEnum(e.source) };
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
            const first = sysctlTruth(rule.sysctl);
            const observed = if (rule.extra_sysctl) |property| rules.conjunction(first, sysctlTruth(property)) else first;
            if (observed != .unknown) {
                e.known.addFeature(@intFromEnum(rule.feature));
                if (observed == .yes) e.yes.addFeature(@intFromEnum(rule.feature));
            }
        }
        e.scope = .process;
        e.source = .sysctl;
    } else if (comptime builtin.cpu.arch == .aarch64 and builtin.os.tag == .linux) {
        const file = std.Io.Dir.cwd().openFile(io, "/proc/self/auxv", .{}) catch return .{ ._evidence = e, ._seal = seal(e) };
        defer file.close(io);
        var buffer: [4096]u8 = undefined;
        var reader = file.reader(io, &buffer);
        var bytes: [4096]u8 = undefined;
        const len = reader.interface.readSliceShort(&bytes) catch return .{ ._evidence = e, ._seal = seal(e) };
        var i: usize = 0;
        while (i + 16 <= len) : (i += 16) {
            const tag = std.mem.bytesToValue(usize, bytes[i..][0..8]);
            const value = std.mem.bytesToValue(usize, bytes[i + 8 ..][0..8]);
            for (rules.arm) |rule| if (tag == rule.aux) {
                e.known.addFeature(@intFromEnum(rule.feature));
                if (rules.armBits(rule, value)) e.yes.addFeature(@intFromEnum(rule.feature));
            };
        }
        e.scope = .process;
        e.source = .hwcap;
    }
    // The compiled floor is a deployment promise, independent of probe success.
    e.yes.addFeatureSet(builtin.cpu.features);
    e.known.addFeatureSet(builtin.cpu.features);
    return .{ ._evidence = e, ._seal = seal(e) };
}
