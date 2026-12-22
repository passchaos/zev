const std = @import("std");
const kernels = @import("kernels.zig");
const m = @import("../dispatch/model.zig");

pub fn add(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    switch (target.result.os.tag) {
        .linux, .macos, .windows => {},
        else => return,
    }
    switch (target.result.cpu.arch) {
        .aarch64 => addFor(b, target, optimize, .arm_neon),
        .x86_64 => addFor(b, target, optimize, .x86_v2),
        else => {},
    }
}

fn addFor(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, comptime profile: m.Profile) void {
    const dep = b.allocator.create(std.Build.Dependency) catch @panic("OOM");
    dep.* = .{ .builder = b };
    const api = .{ .countStarts = .{ .signature = fn ([]const u8) usize, .length_arg = 0, .cases = .{.{ .profile = profile, .entry = "countSpecial", .requires_len = 16, .prefer_from = 64 }} } };
    const baseline = b.resolveTargetQuery(.{ .cpu_arch = target.result.cpu.arch, .os_tag = target.result.os.tag, .abi = target.result.abi, .cpu_model = .baseline });
    const scoped = kernels.addKernels(b, dep, .{ .name = "thread-scoped", .source = b.path("tests/thread_plan/kernels.zig"), .target = baseline, .optimize = optimize, .scope = .thread, .observe_calls = true, .object_backend = .llvm }, api);
    const shared = kernels.addKernels(b, dep, .{ .name = "thread-process", .source = b.path("tests/thread_plan/kernels.zig"), .target = baseline, .optimize = optimize, .observe_calls = true, .object_backend = .llvm }, api);
    const direct = kernels.addKernels(b, dep, .{ .name = "thread-direct", .source = b.path("tests/thread_plan/kernels.zig"), .target = baseline, .optimize = optimize, .scope = .thread, .mode = .direct, .observe_calls = true }, api);
    const exe = b.addExecutable(.{ .name = "zev-thread-plan", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/thread_plan/consumer.zig"),
        .target = baseline,
        .optimize = optimize,
        .imports = &.{ .{ .name = "scoped", .module = scoped }, .{ .name = "shared", .module = shared }, .{ .name = "thread_direct", .module = direct }, .{ .name = "fork_checks", .module = b.createModule(.{ .root_source_file = b.path("tests/support/thread_fork.zig"), .target = baseline, .optimize = optimize }) } },
    }), .use_llvm = true });
    b.step("thread-plan-artifact", "Install real thread-bound and process Plan behavior checks").dependOn(&b.addInstallArtifact(exe, .{}).step);
    const run = b.addSystemCommand(&.{"python3"});
    run.addFileArg(b.path("tools/check_thread_plan.py"));
    run.addArg("--artifact");
    run.addFileArg(exe.getEmittedBin());
    b.step("test-thread-plan", "Verify real thread ownership and rejection before entering a kernel").dependOn(&run.step);
    if (target.result.os.tag == .linux and target.result.cpu.arch == .x86_64) {
        const hotplug = b.addExecutable(.{ .name = "zev-x86-hotplug-guest", .root_module = b.createModule(.{
            .root_source_file = b.path("tests/thread_plan/hotplug_guest.zig"),
            .target = baseline,
            .optimize = optimize,
            .imports = &.{ .{ .name = "scoped", .module = scoped }, .{ .name = "shared", .module = shared } },
        }), .use_llvm = true });
        b.step("x86-hotplug-guest-artifact", "Install the isolated Linux CPU hotplug guest init").dependOn(&b.addInstallArtifact(hotplug, .{}).step);
        b.step("test-x86-hotplug-guest-audit", "Audit ISA isolation in the Linux CPU hotplug guest init").dependOn(&kernels.auditKernelGroups(b, hotplug, &.{ scoped, shared }).step);
        const affinity = b.addSystemCommand(&.{"python3"});
        affinity.addFileArg(b.path("tools/check_thread_affinity.py"));
        affinity.addArg("--artifact");
        affinity.addFileArg(exe.getEmittedBin());
        affinity.addArg("--output");
        const report = affinity.addOutputFileArg("thread_affinity.json");
        b.step("test-thread-affinity", "Verify Linux affinity transitions and discard an incomplete online topology").dependOn(&affinity.step);
        b.step("thread-affinity-report", "Execute Linux affinity transitions and install their evidence").dependOn(&b.addInstallFile(report, "thread-affinity/execution.json").step);
    }
    if (target.result.os.tag == .linux or target.result.os.tag == .macos) {
        const lifecycle = b.addSystemCommand(&.{"python3"});
        lifecycle.addFileArg(b.path("tools/check_thread_fork.py"));
        lifecycle.addArg("--artifact");
        lifecycle.addFileArg(exe.getEmittedBin());
        lifecycle.addArg("--output");
        _ = lifecycle.addOutputFileArg("thread_fork.json");
        b.step("test-thread-fork", "Reject inherited Hosts and stale calls after fork reinitialization").dependOn(&lifecycle.step);
    }
    b.step("test-thread-plan-audit", "Audit thread-bound and process kernel ISA boundaries").dependOn(&kernels.auditKernelGroups(b, exe, &.{ scoped, shared, direct }).step);
    const negative = b.step("test-thread-plan-negative", "Reject process and thread Host interchange at compile time");
    for (0..2) |operation| {
        const options = b.addOptions();
        options.addOption(usize, "operation", operation);
        const module = b.createModule(.{
            .root_source_file = b.path("tests/thread_plan/negative_host.zig"),
            .target = baseline,
            .optimize = optimize,
            .imports = &.{ .{ .name = "scoped", .module = scoped }, .{ .name = "shared", .module = shared } },
        });
        module.addOptions("negative_options", options);
        const object = b.addExecutable(.{ .name = b.fmt("thread-host-negative-{d}", .{operation}), .root_module = module, .use_llvm = true });
        object.expect_errors = .{ .contains = if (operation == 0) "expected type 'probe.ThreadHost', found 'probe.Host'" else "expected type 'probe.Host', found 'probe.ThreadHost'" };
        negative.dependOn(&object.step);
    }
}
