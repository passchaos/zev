const std = @import("std");
const builtin = @import("builtin");
const m = @import("model.zig");

pub const key_ima_ext_0: i64 = 4;
pub const ima_v: u64 = 1 << 2;
pub const Pair = extern struct { key: i64 = key_ima_ext_0, value: u64 = 0 };

pub fn decode(result: usize, key: i64, value: u64) m.Truth {
    if (result != 0 or key != key_ima_ext_0) return .unknown;
    return if (value & ima_v != 0) .yes else .no;
}

pub const Observation = struct { isa: m.Truth = .unknown, failure: ?m.ProbeFailure = null };

/// Empty CPU mask requests the common capabilities of all online CPUs.
pub fn probe() Observation {
    if (comptime builtin.cpu.arch == .riscv64 and builtin.os.tag == .linux) {
        var pair: Pair = .{};
        const result = std.os.linux.syscall5(.riscv_hwprobe, @intFromPtr(&pair), 1, 0, 0, 0);
        const isa = decode(result, pair.key, pair.value);
        return .{ .isa = isa, .failure = if (isa == .unknown) .{
            .stage = .hwprobe,
            .reason = if (result > std.math.maxInt(isize) or pair.key == -1) .capability_unknown else .invalid_data,
        } else null };
    } else return .{ .failure = .{ .stage = .platform, .reason = .unsupported_platform } };
}
