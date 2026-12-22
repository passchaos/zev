const std = @import("std");
const rvv = @import("rvv_state");

pub fn main(init: std.process.Init) !void {
    const hwcap = std.c.getauxval(std.elf.AT_HWCAP);
    const vector = hwcap & (1 << 21) != 0;
    const observed = rvv.probe(init.io);
    if ((observed.elf_vector == .yes) != vector or observed.elf_vector == .unknown or observed.auxv_failure != null) return error.IncorrectRealHwcaps;
    const Pair = extern struct { key: i64 = 4, value: u64 = 0 };
    var pair: Pair = .{};
    const hardware_result = std.os.linux.syscall5(.riscv_hwprobe, @intFromPtr(&pair), 1, 0, 0, 0);
    if (hardware_result == 0 and pair.key == 4) {
        const expected: @TypeOf(observed.isa) = if (pair.value & 4 != 0) .yes else .no;
        if (observed.isa != expected or observed.isa_source != .hwprobe) return error.IncorrectHardwareProbe;
    } else if (vector) {
        if (observed.isa != .yes or observed.isa_source != .hwcap) return error.MissingIndependentHwcaps;
    } else if (observed.isa != .unknown or observed.isa_source != .unknown) return error.StaleElfGrantedHardware;
    const kernel_result = std.os.linux.prctl(70, 0, 0, 0, 0);
    if (kernel_result > std.math.maxInt(isize)) {
        if (observed.permission != .unknown or observed.control != null) return error.FailedControlGrantedPermission;
        const failure = observed.state_failure orelse return error.MissingControlFailure;
        if (failure.stage != .rvv_state or failure.reason != .capability_unknown) return error.IncorrectControlFailure;
    } else {
        const current = kernel_result & 3;
        const next = (kernel_result >> 2) & 3;
        if (kernel_result & ~@as(usize, 31) != 0 or current == 3 or next == 3) {
            if (observed.permission != .unknown or observed.control != null) return error.InvalidControlGrantedPermission;
        } else {
            const control = observed.control orelse return error.MissingRealControl;
            if (@intFromEnum(control.current) != current or @intFromEnum(control.next) != next or control.inherit != (kernel_result & 16 != 0)) return error.IncorrectRealControl;
            const expected: @TypeOf(observed.permission) = switch (current) {
                0 => .unknown,
                1 => .no,
                2 => .yes,
                else => unreachable,
            };
            if (observed.permission != expected) return error.IncorrectCurrentPermission;
        }
    }
    std.debug.print("rvv state hwcap=0x{x} elf_vector={s} isa={s} source={s} permission={s} control=0x{x} checked=true\n", .{ hwcap, @tagName(observed.elf_vector), @tagName(observed.isa), @tagName(observed.isa_source), @tagName(observed.permission), kernel_result });
}
