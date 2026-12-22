const std = @import("std");
const builtin = @import("builtin");

// Run before spawning application workers. The child creates its own I/O and
// reinitializes its execution domain, as required by the thread Plan contract.
pub fn check(comptime K: type, host: K.Host, plan: K.Plan, stale_call: bool) !void {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.UnsupportedForkPlatform;
    const cached = std.Thread.getCurrentId();
    try host._owner.checkCold();
    const pid = try fork();
    if (pid == 0) {
        child(K, host, plan, cached, stale_call) catch |err| {
            std.debug.print("thread_plan fork failure error={s}\n", .{@errorName(err)});
            std.process.exit(80);
        };
        std.process.exit(0);
    }
    try wait(pid, if (stale_call) 77 else 0);
    // Copy-on-write identity updates and observations in the child must leave
    // the parent's existing Plan valid.
    try host._owner.checkCold();
    try plan.checkThread();
    if (plan.countStarts("parent") != 6) return error.ParentPlanChanged;
    std.debug.print("thread_plan fork mode={s} stale_call={s} parent=passed id={s}\n", .{ @tagName(K.Manifest.mode), if (stale_call) "blocked" else "skipped", K.build_id });
}

fn child(comptime K: type, host: K.Host, plan: K.Plan, cached: std.Thread.Id, stale_call: bool) !void {
    // Check the inherited Host before capture/probe can repair the TLS key.
    // On Linux this specifically exposes std.Thread's inherited cached TID.
    if (host._owner.checkCold()) |_| return error.InheritedIdentityAccepted else |err| {
        if (err != error.WrongThread) return err;
    }
    if (K.resolveWith(host, .{})) |_| return error.InheritedHostAccepted else |err| {
        if (err != error.WrongThread) return err;
    }
    var threaded = std.Io.Threaded.init(.failing, .{ .async_limit = .nothing, .concurrent_limit = .nothing });
    defer threaded.deinit();
    const fresh_host = K.probe(threaded.io());
    if (fresh_host._owner.native == host._owner.native or fresh_host._owner.id == host._owner.id) return error.InheritedOwnerReused;
    const fresh = try K.resolveWith(fresh_host, .{ .pick = .available });
    try fresh.checkThread();
    if (plan.checkThread()) |_| return error.StalePlanAccepted else |err| {
        if (err != error.WrongThread) return err;
    }
    if (K.resolveWith(host, .{})) |_| return error.StaleHostAccepted else |err| {
        if (err != error.WrongThread) return err;
    }
    if (stale_call) {
        // The consumer's panic handler proves no actual kernel entry ran.
        _ = plan.countStarts("stale child");
        return error.StaleCallReturned;
    }
    const selected = fresh.explain(.countStarts, 5).selected;
    const before = K.observed(.countStarts, selected);
    if (fresh.countStarts("child") != 5) return error.FreshPlanIncorrect;
    if (K.observed(.countStarts, selected) != before + 1) return error.FreshEntryNotObserved;
    std.debug.print("thread_plan fork child cached_std={s} old_host=rejected old_plan=rejected fresh=passed id={s}\n", .{ if (std.Thread.getCurrentId() == cached) "stale" else "fresh", K.build_id });
}

fn fork() !std.posix.pid_t {
    if (comptime builtin.os.tag == .linux) {
        const result = std.os.linux.fork();
        if (std.os.linux.errno(result) != .SUCCESS) return error.ForkFailed;
        return @intCast(result);
    }
    const result = std.c.fork();
    if (result < 0) return error.ForkFailed;
    return result;
}

fn wait(pid: std.posix.pid_t, expected: u8) !void {
    var status: u32 = 0;
    while (true) {
        if (comptime builtin.os.tag == .linux) {
            const result = std.os.linux.waitpid(pid, &status, 0);
            const err = std.os.linux.errno(result);
            if (err == .INTR) continue;
            if (err != .SUCCESS or result != @as(usize, @intCast(pid))) return error.WaitFailed;
        } else {
            const result = std.c.waitpid(pid, @ptrCast(&status), 0);
            if (result < 0 and std.c._errno().* == @intFromEnum(std.c.E.INTR)) continue;
            if (result != pid) return error.WaitFailed;
        }
        if (status != @as(u32, expected) << 8) return error.ForkChildFailed;
        return;
    }
}
