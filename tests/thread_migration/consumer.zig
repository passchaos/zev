const std = @import("std");
const builtin = @import("builtin");
const scoped = @import("scoped");
const dispatch = @import("dispatch");
const Mover = @import("fiber.zig").Mover;
const guest = @import("migration_options").guest;

const extra: scoped.Profile = switch (builtin.cpu.arch) {
    .x86_64 => .x86_v2,
    .riscv64 => .riscv_v,
    else => .arm_neon,
};
const probe_io = builtin.os.tag == .linux;

pub const panic = std.debug.FullPanic(onPanic);
fn onPanic(message: []const u8, _: ?usize) noreturn {
    if (!std.mem.eql(u8, message, "zev thread plan used by a different thread")) std.process.exit(79);
    for (0..@typeInfo(scoped.Profile).@"enum".fields.len) |i| {
        if (scoped.observed(.countStarts, @enumFromInt(i)) != 0) std.process.exit(78);
    }
    std.debug.print("thread_migration wrong_thread entries=0 id={s}\n", .{scoped.build_id});
    std.process.exit(77);
}

const Records = struct {
    source_host: scoped.Host,
    source_plan: scoped.Plan,
    worker_key: dispatch.probe.thread.Key = undefined,
    host: scoped.Host = undefined,
    plan: scoped.Plan = undefined,
    bad_call: bool,
    selected: scoped.Profile = .base,
    calls: usize = 0,

    fn get(mover: *Mover) *Records {
        return @ptrCast(@alignCast(mover.context));
    }

    fn worker(mover: *Mover) void {
        get(mover).worker_key = dispatch.probe.thread.capture();
    }

    fn work(mover: *Mover) !void {
        const self = get(mover);
        try self.source_plan.checkThread();
        // macOS probe uses synchronous sysctl, so it has no I/O suspension
        // point. Exercise only the real switch driver there; Linux must yield
        // inside the genuine probe's file-open callback.
        if (!probe_io) try mover.io().checkCancel();
        self.host = scoped.probe(mover.io());
        if (!mover.moved or self.host._owner.native != mover.destination_native or
            self.host._owner.id != self.worker_key.id or self.host._owner.id == self.source_host._owner.id)
            return error.WrongDestinationBinding;
        _ = try dispatch.probe.inspectThread(self.host);
        if (probe_io) {
            const facts = self.host._evidence;
            if (facts.scope != .unknown or facts.failure == null or facts.failure.?.stage != .thread_scope or facts.failure.?.reason != .scope_changed)
                return error.MigratedProbeAccepted;
            if (facts.sve != .unknown or facts.sve_vector_bytes != null or facts.rvv != .unknown or facts.rvv_control != null)
                return error.StaleVectorStateRetained;
            if (facts.source != .baseline or facts.xsave != .unknown or facts.avx != .unknown or facts.avx512 != .unknown or
                !std.mem.eql(usize, &facts.yes.ints, &builtin.cpu.features.ints) or !std.mem.eql(usize, &facts.known.ints, &builtin.cpu.features.ints))
                return error.StaleCpuFactsRetained;
            if (scoped.resolveWith(self.host, .{ .require = .{ .countStarts = extra } })) |_| return error.MigratedForceAccepted else |err| {
                if (err != error.UnavailableProfile) return err;
            }
        }
        self.plan = try scoped.resolveWith(self.host, .{ .pick = .available });
        try self.plan.checkThread();
        const explanation = self.plan.explain(.countStarts, 65);
        if (probe_io and (explanation.selected != .base or explanation.reasons[0] != .probe_unknown or explanation.probe_failure.?.stage != .thread_scope))
            return error.WrongFallbackExplanation;
        self.selected = explanation.selected;
        if (!self.bad_call) {
            const before = scoped.observed(.countStarts, self.selected);
            const bytes = [_]u8{0x41} ** 65;
            if (self.plan.countStarts(&bytes) != bytes.len) return error.WrongFallbackResult;
            self.calls = scoped.observed(.countStarts, self.selected) - before;
            if (self.calls != 1 or (probe_io and scoped.observed(.countStarts, extra) != 0)) return error.WrongObservedEntry;
        }
        if (self.source_plan.checkThread()) |_| return error.MigratedCallerRetainedSourceIdentity else |err| {
            if (err != error.WrongThread) return err;
        }
    }
};

fn run(init: std.process.Init) !void {
    var args = try init.minimal.args.iterateAllocator(init.gpa);
    defer args.deinit();
    _ = args.next();
    const mode = args.next() orelse "good";
    const source_host = scoped.probe(init.io);
    const source_plan = try scoped.resolveWith(source_host, .{ .pick = .available });
    var records: Records = .{ .source_host = source_host, .source_plan = source_plan, .bad_call = std.mem.eql(u8, mode, "bad") };
    var mover: Mover = .{ .base_io = init.io, .context = &records, .initialize_worker = Records.worker, .body = Records.work };
    try mover.run();
    try source_host._owner.checkCold();
    try source_plan.checkThread();
    if (scoped.resolveWith(records.host, .{})) |_| return error.ForeignHostAccepted else |err| {
        if (err != error.WrongThread) return err;
    }
    if (records.plan.checkThread()) |_| return error.ForeignPlanAccepted else |err| {
        if (err != error.WrongThread) return err;
    }
    if (records.bad_call) {
        _ = records.plan.countStarts("foreign plan");
        return error.ForeignCallReturned;
    }
    if (source_plan.countStarts("source") != 6) return error.SourcePlanChanged;
    std.debug.print("thread_migration mode={s} native_changed=yes hook={s} selected={s} source_plan=valid foreign_host=rejected foreign_plan=rejected calls={d} id={s}\n", .{
        if (probe_io) "probe" else "driver", if (probe_io) "dirOpenFile" else "checkCancel", @tagName(records.selected), records.calls, scoped.build_id,
    });
}

fn checkGuestBadCall() !void {
    const linux = std.os.linux;
    const pid = linux.fork();
    if (linux.errno(pid) != .SUCCESS) return error.GuestForkFailed;
    if (pid == 0) {
        const argv = [_:null]?[*:0]const u8{ "/init", "bad" };
        const env = [_:null]?[*:0]const u8{};
        _ = linux.execve("/init", &argv, &env);
        linux.exit_group(88);
    }
    var status: u32 = 0;
    while (true) {
        const waited = linux.waitpid(@intCast(pid), &status, 0);
        if (linux.errno(waited) == .INTR) continue;
        if (waited != pid or status != 77 << 8) return error.GuestBadCallNotRejected;
        return;
    }
}

fn powerOff() noreturn {
    const linux = std.os.linux;
    _ = linux.reboot(.MAGIC1, .MAGIC2, .POWER_OFF, null);
    linux.exit_group(99);
}

pub fn main(init: std.process.Init) void {
    const pid_one = if (comptime guest) std.os.linux.getpid() == 1 else false;
    if (comptime guest) {
        if (pid_one and std.os.linux.mount("proc", "/proc", "proc", 0, 0) != 0) {
            std.debug.print("thread_migration failure=ProcMountFailed id={s}\n", .{scoped.build_id});
            powerOff();
        }
    }
    run(init) catch |err| {
        std.debug.print("thread_migration failure={s} id={s}\n", .{ @errorName(err), scoped.build_id });
        if (comptime guest) if (pid_one) powerOff();
        std.process.exit(80);
    };
    if (comptime guest) {
        if (pid_one) {
            checkGuestBadCall() catch |err| {
                std.debug.print("thread_migration failure={s} id={s}\n", .{ @errorName(err), scoped.build_id });
                powerOff();
            };
            std.debug.print("thread_migration guest status=passed bad_entries=0 id={s}\n", .{scoped.build_id});
            powerOff();
        }
    }
}
