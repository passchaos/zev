const std = @import("std");
const builtin = @import("builtin");
const m = @import("model.zig");

pub const get_control = 70; // PR_RISCV_V_GET_CONTROL, Linux UAPI.
pub const v_hwcap: u64 = 1 << ('V' - 'A');
pub const Setting = enum(u2) { default = 0, off = 1, on = 2 };
pub const Control = struct { current: Setting, next: Setting, inherit: bool };

/// Current and next-exec states are independent. Reserved encodings reject.
pub fn decode(result: usize) ?Control {
    if (result & ~@as(usize, 0x1f) != 0) return null;
    const current = result & 3;
    const next = (result >> 2) & 3;
    if (current == 3 or next == 3) return null;
    return .{ .current = @enumFromInt(current), .next = @enumFromInt(next), .inherit = result & 16 != 0 };
}

pub fn permission(state: Control) m.Truth {
    return switch (state.current) {
        .default => .unknown,
        .off => .no,
        .on => .yes,
    };
}

/// Thread-local observations, not a sealed Host or authorization to bind code.
/// A future thread-bound Plan must establish and preserve this observation's scope.
pub const Observation = struct {
    elf_vector: m.Truth = .unknown,
    isa: m.Truth = .unknown,
    isa_source: enum { unknown, hwprobe, hwcap } = .unknown,
    permission: m.Truth = .unknown,
    control: ?Control = null,
    auxv_failure: ?m.ProbeFailure = null,
    hwprobe_failure: ?m.ProbeFailure = null,
    state_failure: ?m.ProbeFailure = null,
};

/// Known HWPROBE facts take precedence. Absent ELF bits do not prove ISA absence.
pub fn usableIsa(hardware: m.Truth, elf: m.Truth) m.Truth {
    if (hardware != .unknown) return hardware;
    return if (elf == .yes) .yes else .unknown;
}

pub fn probe(io: std.Io) Observation {
    var observed: Observation = .{};
    if (comptime builtin.cpu.arch != .riscv64 or builtin.os.tag != .linux) {
        observed.state_failure = .{ .stage = .platform, .reason = .unsupported_platform };
        return observed;
    }
    const auxv = @import("auxv64.zig");
    if (auxv.read(io)) |caps| {
        if (caps.hwcap) |hwcap| {
            observed.elf_vector = if (hwcap & v_hwcap != 0) .yes else .no;
        } else observed.auxv_failure = .{ .stage = .auxv, .reason = .incomplete_data };
    } else |err| observed.auxv_failure = auxv.failure(err);
    const hardware = @import("rvv_hwprobe.zig").probe();
    observed.hwprobe_failure = hardware.failure;
    observed.isa = usableIsa(hardware.isa, observed.elf_vector);
    observed.isa_source = if (hardware.isa != .unknown) .hwprobe else if (observed.elf_vector == .yes) .hwcap else .unknown;
    const result = std.os.linux.prctl(get_control, 0, 0, 0, 0);
    if (result > std.math.maxInt(isize)) {
        observed.state_failure = .{ .stage = .rvv_state, .reason = .capability_unknown };
        return observed;
    }
    const state = decode(result) orelse {
        observed.state_failure = .{ .stage = .rvv_state, .reason = .invalid_data };
        return observed;
    };
    observed.control = state;
    observed.permission = permission(state);
    if (observed.permission == .unknown) observed.state_failure = .{ .stage = .rvv_state, .reason = .capability_unknown };
    return observed;
}
