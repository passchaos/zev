const std = @import("std");
const builtin = @import("builtin");
const scoped = @import("scoped");
const shared = @import("shared");
const direct = @import("thread_direct");
const fork_checks = @import("fork_checks");
var rejected_build_id: []const u8 = scoped.build_id;

pub const panic = std.debug.FullPanic(onPanic);
fn onPanic(message: []const u8, _: ?usize) noreturn {
    if (!std.mem.eql(u8, message, "zev thread plan used by a different thread")) std.process.exit(79);
    var calls: usize = 0;
    for (0..@typeInfo(scoped.Profile).@"enum".fields.len) |i| {
        calls += scoped.observed(.countStarts, @enumFromInt(i));
        calls += direct.observed(.countStarts, @enumFromInt(i));
    }
    if (calls != 0) std.process.exit(78);
    std.debug.print("thread_plan wrong_thread entries=0 id={s}\n", .{rejected_build_id});
    std.process.exit(77);
}

pub fn main(init: std.process.Init) !void {
    var args = try init.minimal.args.iterateAllocator(init.gpa);
    defer args.deinit();
    _ = args.next();
    const mode = args.next() orelse "good";
    if (comptime builtin.os.tag == .linux and builtin.cpu.arch == .x86_64) {
        if (std.mem.eql(u8, mode, "affinity")) return @import("affinity.zig").run(init.io);
    }
    if (std.mem.endsWith(u8, mode, "direct")) rejected_build_id = direct.build_id;
    const host = scoped.probe(init.io);
    const plan = try scoped.resolveWith(host, .{ .pick = .available });
    const simple = try direct.resolve(init.io, .{});
    if (std.mem.startsWith(u8, mode, "fork")) {
        const plain = std.mem.endsWith(u8, mode, "direct");
        const stale = std.mem.indexOf(u8, mode, "bad") != null;
        if (plain) try fork_checks.check(direct, host, simple, stale) else try fork_checks.check(scoped, host, plan, stale);
        return;
    }
    if (std.mem.eql(u8, mode, "bad") or std.mem.eql(u8, mode, "bad-direct")) {
        const Bad = struct {
            fn run(current: scoped.Plan, baseline: direct.Plan, plain: bool) void {
                if (plain) _ = baseline.countStarts("wrong thread") else _ = current.countStarts("wrong thread");
                std.process.exit(78);
            }
        };
        const worker = try std.Thread.spawn(.{}, Bad.run, .{ plan, simple, std.mem.eql(u8, mode, "bad-direct") });
        worker.join();
        return error.MissingThreadRejection;
    }
    const process_host = shared.probe(init.io);
    const process_plan = try shared.resolveWith(process_host, .{ .pick = .available });
    try plan.checkThread();
    try simple.checkThread();
    if (scoped.Manifest.scope != .thread or direct.Manifest.scope != .thread or shared.Manifest.scope != .process) return error.IncorrectScopeManifest;
    const report = plan.explain(.countStarts, 65);
    if (report.scope != .thread or report.thread_owner != host._owner.id) return error.IncorrectThreadExplanation;
    const planned = try scoped.resolveWith(host, .{});
    var input: [273]u8 = undefined;
    for (&input, 0..) |*byte, i| byte.* = @truncate(i * 73 + 11);
    var cases: usize = 0;
    for (0..16) |offset| for (0..258) |length| {
        const bytes = input[offset..][0..length];
        var expected: usize = 0;
        for (bytes) |byte| expected += @intFromBool(byte < 128 or byte >= 192);
        if (plan.countStarts(bytes) != expected or planned.countStarts(bytes) != expected or simple.countStarts(bytes) != expected or process_plan.countStarts(bytes) != expected) return error.IncorrectCount;
        if (length < 16 and plan.explain(.countStarts, length).selected != .base) return error.UnsafeShortRoute;
        if (length < 64 and planned.explain(.countStarts, length).selected != .base) return error.IncorrectPreferredRoute;
        cases += 1;
    };
    const Worker = struct {
        fn run(parent: scoped.Plan, plain: direct.Plan, common: shared.Plan, foreign: scoped.Host, io: std.Io, ok: *bool) void {
            parent.checkThread() catch |err| {
                if (err != error.WrongThread) return;
                plain.checkThread() catch |direct_err| {
                    if (direct_err != error.WrongThread) return;
                    if (scoped.resolveWith(foreign, .{})) |_| return else |host_err| {
                        if (host_err != error.WrongThread) return;
                    }
                    if (direct.resolveWith(foreign, .{})) |_| return else |host_err| {
                        if (host_err != error.WrongThread) return;
                    }
                    const own = scoped.resolve(io, .{ .pick = .available }) catch return;
                    own.checkThread() catch return;
                    if (own.countStarts("Zig") != 3 or common.countStarts("Zig") != 3) return;
                    ok.* = true;
                };
            };
        }
    };
    var ok = false;
    const worker = try std.Thread.spawn(.{}, Worker.run, .{ plan, simple, process_plan, host, init.io, &ok });
    worker.join();
    if (!ok) return error.IncorrectForeignThreadHandling;
    const selected = plan.explain(.countStarts, 65).selected;
    const before = scoped.observed(.countStarts, selected);
    _ = plan.countStarts(input[0..65]);
    if (scoped.observed(.countStarts, selected) != before + 1) return error.WrongObservedEntry;
    std.debug.print("thread_plan mode={s} selected={s} cases={d} foreign_host=rejected shared=passed calls=1 id={s}\n", .{ @tagName(scoped.Manifest.mode), @tagName(selected), cases, scoped.build_id });
}
