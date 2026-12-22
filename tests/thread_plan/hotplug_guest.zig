const std = @import("std");
const scoped = @import("scoped");
const shared = @import("shared");
const checks = @import("x86_checks.zig");
const linux = std.os.linux;

const online_path = "/sys/devices/system/cpu/online";
const cpu1_path = "/sys/devices/system/cpu/cpu1/online";
const Point = enum { before_cpuinfo, before_final_online };

fn expectOnline(cpu1: bool) !void {
    const fd = linux.openat(linux.AT.FDCWD, online_path, .{ .ACCMODE = .RDONLY }, 0);
    if (linux.errno(fd) != .SUCCESS) return error.OpenOnlineFailed;
    defer _ = linux.close(@intCast(fd));
    var bytes: [32]u8 = undefined;
    const n = linux.read(@intCast(fd), &bytes, bytes.len);
    if (n > bytes.len or !std.mem.eql(u8, bytes[0..n], if (cpu1) "0-1\n" else "0\n"))
        return error.UnexpectedOnlineCpus;
}

fn expectCpu(cpu: u1) !void {
    var current: usize = 0;
    if (linux.getcpu(&current, null) != 0 or current != cpu) return error.CpuAffinityLost;
}

fn pin(cpu: u1) !void {
    var mask: linux.cpu_set_t = @splat(0);
    mask[0] = @as(usize, 1) << cpu;
    try linux.sched_setaffinity(0, &mask);
    try expectCpu(cpu);
}

fn setCpu1(online: bool) !void {
    try expectCpu(0);
    const fd = linux.openat(linux.AT.FDCWD, cpu1_path, .{ .ACCMODE = .WRONLY }, 0);
    if (linux.errno(fd) != .SUCCESS) return error.OpenCpu1Failed;
    defer _ = linux.close(@intCast(fd));
    const value = if (online) "1\n" else "0\n";
    if (linux.write(@intCast(fd), value, value.len) != value.len) return error.CpuHotplugWriteFailed;
    try expectOnline(online);
    try expectCpu(0);
}

// Keep all probe I/O real. Interpose on the open only to complete a genuine
// kernel CPU transition at a deterministic point between observations.
const Change = struct {
    var base: std.Io = undefined;
    var point: Point = undefined;
    var cpu1: bool = undefined;
    var online_opens: usize = 0;
    var changed: bool = false;
    var failure: ?anyerror = null;

    fn open(userdata: ?*anyopaque, dir: std.Io.Dir, path: []const u8, options: std.Io.Dir.OpenFileOptions) std.Io.File.OpenError!std.Io.File {
        if (std.mem.eql(u8, path, online_path)) online_opens += 1;
        const at_transition = switch (point) {
            .before_cpuinfo => std.mem.eql(u8, path, "/proc/cpuinfo"),
            .before_final_online => online_opens == 2 and std.mem.eql(u8, path, online_path),
        };
        if (at_transition and !changed) {
            setCpu1(cpu1) catch |err| {
                failure = err;
                return error.Unexpected;
            };
            changed = true;
        }
        return base.vtable.dirOpenFile(userdata, dir, path, options);
    }
};

fn expectStable(comptime K: type, io: std.Io, selected: K.Profile) !void {
    const host = K.probe(io);
    const facts = host._evidence;
    if (facts.scope != K.Manifest.scope or facts.source != .cpuid_cpuinfo or facts.failure != null)
        return error.StableTopologyWasRejected;
    const plan = try K.resolveWith(host, .{ .pick = .available });
    const report = plan.explain(.countStarts, 65);
    if (selected == .base) {
        if (report.reasons[0] != .isa_missing) return error.ExpectedMissingIsa;
        try checks.expectUnavailable(K, host);
    } else {
        const forced = try K.resolveWith(host, .{ .require = .{ .countStarts = .x86_v2 } });
        if (forced.explain(.countStarts, 65).selected != selected) return error.ExpectedAvailableIsa;
    }
    try checks.expectEntry(K, plan, selected);
}

fn expectSse42(expected: bool) !void {
    const flags = asm volatile ("cpuid"
        : [_] "={ecx}" (-> u32),
        : [_] "{eax}" (@as(u32, 1)),
          [_] "{ecx}" (@as(u32, 0)),
        : .{ .eax = true, .ebx = true, .edx = true });
    if ((flags & (1 << 20) != 0) != expected) return error.WrongGuestCpuFeatures;
}

fn mixed(io: std.Io) !void {
    try expectOnline(true);
    try pin(1);
    try expectSse42(false);
    try expectStable(shared, io, .base);
    try expectStable(scoped, io, .base);
    try pin(0);
    try expectSse42(true);
    try expectStable(shared, io, .base);
    try expectStable(scoped, io, .base);
    std.debug.print("thread_hotplug mixed online=0-1 cpu0_sse42=yes cpu1_sse42=no selected=base process_calls=2 thread_calls=2 force=rejected\n", .{});

    try setCpu1(false);
    try expectSse42(true);
    try expectStable(shared, io, .x86_v2);
    try expectStable(scoped, io, .x86_v2);
    std.debug.print("thread_hotplug mixed online=0 cpu0_sse42=yes selected=x86_v2 process_calls=1 thread_calls=1 force=accepted\n", .{});

    try setCpu1(true);
    try pin(1);
    try expectSse42(false);
    try pin(0);
    try expectSse42(true);
    try expectStable(shared, io, .base);
    try expectStable(scoped, io, .base);
    std.debug.print("thread_hotplug mixed status=passed online=0-1 selected=base process_calls=1 thread_calls=1 force=rejected id={s} thread_build={s}\n", .{
        shared.build_id, scoped.build_id,
    });
}

fn stable(io: std.Io, cpu1: bool, selected: shared.Profile) !void {
    try expectOnline(cpu1);
    try expectCpu(0);
    try expectStable(shared, io, selected);
    try expectStable(scoped, io, selected);
    std.debug.print("thread_hotplug stable online={s} selected={s} process_calls=1 thread_calls=1\n", .{
        if (cpu1) "0-1" else "0", @tagName(selected),
    });
}

fn transition(comptime K: type, io: std.Io, point: Point, cpu1: bool) !void {
    try expectOnline(!cpu1);
    Change.base = io;
    Change.point = point;
    Change.cpu1 = cpu1;
    Change.online_opens = 0;
    Change.changed = false;
    Change.failure = null;
    var table = io.vtable.*;
    table.dirOpenFile = Change.open;
    const host = K.probe(.{ .userdata = io.userdata, .vtable = &table });
    if (Change.failure) |err| return err;
    if (!Change.changed or Change.online_opens != @as(usize, if (point == .before_cpuinfo) 1 else 2))
        return error.HotplugTransitionNotObserved;
    try expectOnline(cpu1);
    try checks.expectFloor(host);
    const failure = host._evidence.failure.?;
    if (point == .before_cpuinfo) {
        if (failure.stage != .cpuinfo or failure.reason != .incomplete_data) return error.WrongIncompleteDiagnostic;
    } else {
        if (failure.stage != .online_after or failure.reason != .scope_changed) return error.WrongOnlineChangeDiagnostic;
    }
    try checks.expectUnavailable(K, host);
    const plan = try K.resolveWith(host, .{ .pick = .available });
    const report = plan.explain(.countStarts, 65);
    if (report.reasons[0] != .probe_unknown or report.probe_failure == null or
        !std.meta.eql(report.probe_failure.?, failure)) return error.WrongPlanDiagnostic;
    try checks.expectEntry(K, plan, .base);
    std.debug.print("thread_hotplug transition point={s} online={s} scope={s} stage={s} reason={s} selected=base fallback_calls=1 force=rejected\n", .{
        @tagName(point), if (cpu1) "0-1" else "0", @tagName(K.Manifest.scope), @tagName(failure.stage), @tagName(failure.reason),
    });
}

fn run(init: std.process.Init) !void {
    var args = try init.minimal.args.iterateAllocator(init.gpa);
    defer args.deinit();
    _ = args.next();
    const mode = args.next() orelse return error.ExpectedGuestMode;
    if (linux.mount("proc", "/proc", "proc", 0, 0) != 0 or linux.mount("sysfs", "/sys", "sysfs", 0, 0) != 0)
        return error.GuestMountFailed;
    if (std.mem.eql(u8, mode, "mixed")) return mixed(init.io);
    const selected: shared.Profile = if (std.mem.eql(u8, mode, "v2")) .x86_v2 else if (std.mem.eql(u8, mode, "base")) .base else return error.InvalidGuestMode;
    try pin(0);

    try stable(init.io, true, selected);
    try transition(shared, init.io, .before_final_online, false);
    try stable(init.io, false, selected);
    try transition(scoped, init.io, .before_final_online, true);
    try stable(init.io, true, selected);
    try transition(scoped, init.io, .before_cpuinfo, false);
    try stable(init.io, false, selected);
    try transition(shared, init.io, .before_cpuinfo, true);
    try stable(init.io, true, selected);
    std.debug.print("thread_hotplug status=passed stable=5 interrupted=4 selected={s} online=0-1 id={s} thread_build={s}\n", .{
        @tagName(selected), shared.build_id, scoped.build_id,
    });
}

pub fn main(init: std.process.Init) void {
    if (linux.getpid() != 1) {
        std.debug.print("thread_hotplug failure=GuestInitRequired\n", .{});
        std.process.exit(80);
    }
    run(init) catch |err| std.debug.print("thread_hotplug failure={s}\n", .{@errorName(err)});
    _ = linux.reboot(.MAGIC1, .MAGIC2, .POWER_OFF, null);
    std.process.exit(81);
}
