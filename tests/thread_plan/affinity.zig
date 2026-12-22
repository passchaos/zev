const std = @import("std");
const builtin = @import("builtin");
const scoped = @import("scoped");
const shared = @import("shared");
const linux = std.os.linux;

const CpuSet = [4096 / @sizeOf(usize)]usize;
const online_path = "/sys/devices/system/cpu/online";

fn affinity() !CpuSet {
    var mask: CpuSet = @splat(0);
    const result = linux.syscall3(.sched_getaffinity, 0, @sizeOf(CpuSet), @intFromPtr(&mask));
    if (linux.errno(result) != .SUCCESS) return error.GetAffinityFailed;
    return mask;
}

fn setAffinity(mask: *const CpuSet) !void {
    const result = linux.syscall3(.sched_setaffinity, 0, @sizeOf(CpuSet), @intFromPtr(mask));
    if (linux.errno(result) != .SUCCESS) return error.SetAffinityFailed;
}

fn pin(cpu: usize) !CpuSet {
    var mask: CpuSet = @splat(0);
    mask[cpu / @bitSizeOf(usize)] = @as(usize, 1) << @intCast(cpu % @bitSizeOf(usize));
    try setAffinity(&mask);
    return mask;
}

fn checkAffinity(expected: *const CpuSet, cpu: usize, tid: linux.pid_t) !void {
    const actual = try affinity();
    var current: usize = 0;
    if (!std.mem.eql(usize, &actual, expected) or linux.getcpu(&current, null) != 0 or current != cpu or linux.gettid() != tid)
        return error.AffinityOrThreadChanged;
}

fn exercise(comptime K: type, plan: K.Plan, selected: K.Profile) !void {
    const extra: K.Profile = .x86_v2;
    var bytes: [65]u8 = @splat(0x80);
    @memset(bytes[0..21], 0xc1);
    @memset(bytes[23..44], 0x42);
    const base_before = K.observed(.countStarts, .base);
    const extra_before = K.observed(.countStarts, extra);
    if (plan.explain(.countStarts, bytes.len).selected != selected or plan.countStarts(&bytes) != 42)
        return error.WrongAffinityResult;
    if (K.observed(.countStarts, .base) != base_before + @intFromBool(selected == .base) or
        K.observed(.countStarts, extra) != extra_before + @intFromBool(selected == extra)) return error.WrongAffinityEntry;
}

// Only the final online read is replaced. CPUID, the initial online set, the
// complete proc scan, and the consumer Plan resolver all run normally.
const ChangedOnline = struct {
    var base: std.Io = undefined;
    var opens: usize = 0;

    fn open(userdata: ?*anyopaque, dir: std.Io.Dir, path: []const u8, options: std.Io.Dir.OpenFileOptions) std.Io.File.OpenError!std.Io.File {
        if (std.mem.eql(u8, path, online_path)) {
            opens += 1;
            if (opens == 2) {
                const fd = linux.memfd_create("zev-changed-online", 0);
                if (linux.errno(fd) != .SUCCESS) return error.Unexpected;
                const handle: std.posix.fd_t = @intCast(fd);
                errdefer _ = linux.close(handle);
                const changed = "999999999\n";
                if (linux.write(handle, changed, changed.len) != changed.len or linux.lseek(handle, 0, 0) != 0)
                    return error.Unexpected;
                return .{ .handle = handle, .flags = .{ .nonblocking = false } };
            }
        }
        return base.vtable.dirOpenFile(userdata, dir, path, options);
    }
};

fn checkChangedOnline(io: std.Io) !void {
    ChangedOnline.base = io;
    ChangedOnline.opens = 0;
    var table = io.vtable.*;
    table.dirOpenFile = ChangedOnline.open;
    const host = shared.probe(.{ .userdata = io.userdata, .vtable = &table });
    const facts = host._evidence;
    if (ChangedOnline.opens != 2 or facts.scope != .unknown or facts.source != .baseline or
        facts.failure == null or facts.failure.?.stage != .online_after or facts.failure.?.reason != .scope_changed)
        return error.ChangedOnlineWasAccepted;
    if (!std.mem.eql(usize, &facts.yes.ints, &builtin.cpu.features.ints) or !std.mem.eql(usize, &facts.known.ints, &builtin.cpu.features.ints) or
        facts.xsave != .unknown or facts.avx != .unknown or facts.avx512 != .unknown)
        return error.PartialCpuFactsEscaped;
    if (shared.resolveWith(host, .{ .require = .{ .countStarts = .x86_v2 } })) |_| return error.ChangedOnlineForceAccepted else |err| {
        if (err != error.UnavailableProfile) return err;
    }
    const plan = try shared.resolveWith(host, .{ .pick = .available });
    const report = plan.explain(.countStarts, 65);
    if (report.reasons[0] != .probe_unknown or report.probe_failure.?.stage != .online_after)
        return error.WrongTopologyExplanation;
    try exercise(shared, plan, .base);
}

pub fn run(io: std.Io) !void {
    const original = try affinity();
    var cpus: [2]usize = undefined;
    var count: usize = 0;
    for (original, 0..) |word, i| {
        for (0..@bitSizeOf(usize)) |bit| {
            if (word & (@as(usize, 1) << @intCast(bit)) == 0) continue;
            cpus[count] = i * @bitSizeOf(usize) + bit;
            count += 1;
            if (count == cpus.len) break;
        }
        if (count == cpus.len) break;
    }
    if (count != cpus.len) return error.NeedTwoAllowedCpus;

    const tid = linux.gettid();
    const first_mask = try pin(cpus[0]);
    errdefer setAffinity(&original) catch {};
    try checkAffinity(&first_mask, cpus[0], tid);
    const shared_host = shared.probe(io);
    const scoped_host = scoped.probe(io);
    const first = try scoped.resolveWith(scoped_host, .{ .pick = .available });
    const process = try shared.resolveWith(shared_host, .{ .pick = .available });
    const selected = process.explain(.countStarts, 65).selected;
    if (shared_host._evidence.scope != .process or scoped_host._evidence.scope != .thread) return error.MissingRealScope;
    try exercise(shared, process, selected);
    try exercise(scoped, first, selected);
    try checkAffinity(&first_mask, cpus[0], tid);

    const second_mask = try pin(cpus[1]);
    try checkAffinity(&second_mask, cpus[1], tid);
    const rebound_host = scoped.probe(io);
    const second = try scoped.resolveWith(rebound_host, .{ .pick = .available });
    if (rebound_host._evidence.scope != .thread or rebound_host._owner.id != scoped_host._owner.id) return error.MissingRealScope;
    try exercise(scoped, second, selected);
    // This process Plan's evidence already covered both CPUs.
    try exercise(shared, process, selected);
    try checkAffinity(&second_mask, cpus[1], tid);
    try checkChangedOnline(io);
    try checkAffinity(&second_mask, cpus[1], tid);

    try setAffinity(&original);
    const restored = try affinity();
    if (!std.mem.eql(usize, &original, &restored)) return error.AffinityNotRestored;
    try exercise(shared, process, selected);
    const refreshed = try scoped.resolve(io, .{ .pick = .available });
    try exercise(scoped, refreshed, selected);

    std.debug.print("thread_affinity cpus={d},{d} same_tid=yes restored=yes selected={s} process_calls=3 thread_calls=3 changed_online=injected fallback_calls=1 force=rejected facts=floor id={s} thread_build={s}\n", .{
        cpus[0], cpus[1], @tagName(selected), shared.build_id, scoped.build_id,
    });
}
