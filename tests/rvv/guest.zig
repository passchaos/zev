const std = @import("std");
const linux = std.os.linux;
const state = @import("dispatch").rvv_state;

const plans = @import("rvv_plan");

fn powerOff() noreturn {
    _ = linux.reboot(.MAGIC1, .MAGIC2, .POWER_OFF, null);
    linux.exit_group(99);
}

fn scalar(bytes: []const u8) usize {
    var result: usize = 0;
    for (bytes) |byte| result += @intFromBool(byte < 128 or byte >= 192);
    return result;
}

fn checkInputs(plan: *const plans.Plan, planned: *const plans.Plan, vl_bytes: usize) !usize {
    const selected = plan.explain(.countStarts, 1025).selected;
    const vector = selected == .riscv_v;
    var input: [1041]u8 = undefined;
    for (&input, 0..) |*byte, i| byte.* = @truncate(i * 73 + 11);
    var inputs: usize = 0;
    for (0..16) |offset| for (0..1026) |length| {
        const bytes = input[offset..][0..length];
        if (plan.countStarts(bytes) != scalar(bytes) or planned.countStarts(bytes) != scalar(bytes)) return error.IncorrectCount;
        if (planned.explain(.countStarts, length).selected != .base) return error.UnplannedPromotion;
        inputs += 1;
    };
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    if (std.c.mprotect(@ptrCast(@alignCast(mapping.ptr + page)), page, .{ .READ = true, .WRITE = true }) != 0) return error.ProtectFailed;
    const writable = mapping[page..][0..page];
    @memset(writable, 0x41);
    for (0..(if (vector) vl_bytes else 16) * 2 + 1) |length| {
        if (plan.countStarts(writable[page - length ..]) != length) return error.IncorrectProtectedTail;
    }
    if (plan.countStarts(mapping[0..0]) != 0) return error.EmptyProtectedAccess;
    const before = plans.observed(.countStarts, selected);
    _ = plan.countStarts(input[0..1025]);
    if (plans.observed(.countStarts, selected) != before + 1) return error.IncorrectObservedEntry;
    return inputs;
}

fn offChild(init: std.process.Init) !void {
    const before = state.probe(init.io);
    if (before.elf_vector != .no or before.isa != .yes or before.permission != .no or before.isa_source != .hwprobe) return error.IncorrectDisabledState;
    const disabled = try plans.resolve(init.io, .{ .pick = .available });
    if (disabled.explain(.countStarts, 8).selected != .base or disabled.countStarts("disabled") != 8 or plans.observed(.countStarts, .riscv_v) != 0) return error.DisabledVectorExecuted;
    if (plans.resolve(init.io, .{ .require = .{ .countStarts = .riscv_v } })) |_| return error.UnsafeForcedDisabledProfile else |err| {
        if (err != error.UnavailableProfile) return err;
    }
    // Test process only: libraries never change the parent's vector policy.
    const enabled = linux.prctl(69, 2, 0, 0, 0);
    if (enabled != 0) return error.EnableFailed;
    const after = state.probe(init.io);
    if (after.elf_vector != .no or after.isa != .yes or after.permission != .yes) return error.StaleElfDeniedCurrentPermission;
    const enabled_plan = try plans.resolve(init.io, .{ .pick = .available });
    if (enabled_plan.explain(.countStarts, 7).selected != .riscv_v or enabled_plan.countStarts("enabled") != 7 or plans.observed(.countStarts, .riscv_v) != 1) return error.ReenabledKernelFailed;
    if (disabled.explain(.countStarts, 8).selected != .base) return error.StalePlanPromoted;
    std.debug.print("rvv guest transition elf=no isa=yes before=no after=yes calls=1\n", .{});
}

fn checkOffExec(init: std.process.Init) !void {
    const original = linux.prctl(70, 0, 0, 0, 0);
    if (original > std.math.maxInt(isize) or original & 3 != 2) return error.MissingOriginalControl;
    const denied = linux.prctl(69, 1, 0, 0, 0);
    if (denied != 0 -% @as(usize, @intFromEnum(linux.E.PERM))) return error.DisabledOnThread;
    if (linux.prctl(69, 4 | 16, 0, 0, 0) != 0) return error.NextExecPolicyFailed;
    const still_on = state.probe(init.io);
    if (still_on.permission != .yes or still_on.control.?.next != .off or !still_on.control.?.inherit) return error.NextExecChangedCurrentState;
    const pid = linux.fork();
    if (pid > std.math.maxInt(isize)) return error.ForkFailed;
    if (pid == 0) {
        const argv = [_:null]?[*:0]const u8{ "/init", "off" };
        const env = [_:null]?[*:0]const u8{};
        _ = linux.execve("/init", &argv, &env);
        linux.exit_group(80);
    }
    if (linux.prctl(69, original & ~@as(usize, 3), 0, 0, 0) != 0) return error.RestoreExecPolicyFailed;
    var status: u32 = 0;
    if (linux.waitpid(@intCast(pid), &status, 0) != pid or status != 0) return error.OffChildFailed;
}

fn run(init: std.process.Init) !void {
    if (linux.getpid() != 1) return offChild(init);
    if (linux.mount("proc", "/proc", "proc", 0, 0) != 0) return error.ProcMountFailed;
    const observed = state.probe(init.io);
    if (observed.auxv_failure != null or observed.hwprobe_failure != null or observed.isa_source != .hwprobe) return error.MissingRealKernelFacts;
    const host = plans.probe(init.io);
    const plan = try plans.resolveWith(host, .{ .pick = .available });
    const planned = try plans.resolveWith(host, .{});
    try @import("fork_checks").check(plans, host, plan, false);
    const vector = observed.isa == .yes and observed.permission == .yes;
    if ((plan.explain(.countStarts, 1025).selected == .riscv_v) != vector) return error.IncorrectPlanAdmission;
    if (plan.explain(.countStarts, 1025).scope != .thread or plan.explain(.countStarts, 1025).rvv_control != host._evidence.rvv_control) return error.IncorrectPlanDiagnostic;
    if (vector) {
        const required = try plans.resolveWith(host, .{ .require = .{ .countStarts = .riscv_v } });
        if (required.countStarts("required") != 8) return error.IncorrectRequiredKernel;
    } else if (plans.resolveWith(host, .{ .require = .{ .countStarts = .riscv_v } })) |_| return error.UnsafeForcedProfile else |err| {
        if (err != error.UnavailableProfile) return err;
    }
    if (observed.isa == .yes and !vector) return error.VectorPermissionNotEnabled;
    if ((observed.elf_vector == .yes) != vector) return error.IncorrectElfAvailability;
    const vl_bytes = plan.vectorBytes();
    if (vector and (vl_bytes < 16 or vl_bytes > 8192 or !std.math.isPowerOfTwo(vl_bytes))) return error.InvalidRealVectorLength;
    const inputs = try checkInputs(&plan, &planned, vl_bytes);
    if (vector) try checkOffExec(init);
    std.debug.print("rvv guest status=passed isa={s} permission={s} selected={s} vl_bytes={d} inputs={d} protected_tails={d} calls={d} transitions={d} plan=thread build_id={s}\n", .{ @tagName(observed.isa), @tagName(observed.permission), if (vector) "rvv" else "base", vl_bytes, inputs, (if (vector) vl_bytes else 16) * 2 + 1, @intFromBool(vector), @intFromBool(vector), plans.build_id });
}

pub fn main(init: std.process.Init) void {
    run(init) catch |err| {
        std.debug.print("rvv guest failure error={s}\n", .{@errorName(err)});
        if (linux.getpid() != 1) linux.exit_group(81);
        powerOff();
    };
    if (linux.getpid() != 1) linux.exit_group(0);
    powerOff();
}
