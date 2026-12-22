const std = @import("std");
const kernels = @import("kernels.zig");
const m = @import("../dispatch/model.zig");

pub fn add(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const linux_riscv = b.resolveTargetQuery(.{ .cpu_arch = .riscv64, .os_tag = .linux, .abi = .musl, .cpu_model = .baseline });
    addFor(b, linux_riscv, optimize, .riscv_v, true);
    if (target.result.os.tag != .linux and target.result.os.tag != .macos) return;
    switch (target.result.cpu.arch) {
        .x86_64 => addFor(b, target, optimize, .x86_v2, false),
        .aarch64 => addFor(b, target, optimize, .arm_neon, false),
        .riscv64 => if (target.result.os.tag == .linux) addFor(b, target, optimize, .riscv_v, false),
        else => {},
    }
}

fn addFor(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, comptime profile: m.Profile, guest: bool) void {
    const baseline = b.resolveTargetQuery(.{ .cpu_arch = target.result.cpu.arch, .os_tag = target.result.os.tag, .abi = target.result.abi, .cpu_model = .baseline });
    const dep = b.allocator.create(std.Build.Dependency) catch @panic("OOM");
    dep.* = .{ .builder = b };
    const name = if (guest) "thread-migration-guest" else "thread-migration";
    const module = kernels.addKernels(b, dep, .{ .name = name, .source = b.path("tests/thread_plan/kernels.zig"), .target = baseline, .optimize = optimize, .scope = .thread, .observe_calls = true, .object_backend = .llvm }, .{
        .countStarts = .{ .signature = fn ([]const u8) usize, .length_arg = 0, .cases = .{.{ .profile = profile, .entry = "countSpecial", .requires_len = 16, .prefer_from = 64 }} },
    });
    const exe = b.addExecutable(.{ .name = b.fmt("zev-{s}", .{name}), .root_module = b.createModule(.{
        .root_source_file = b.path("tests/thread_migration/consumer.zig"),
        .target = baseline,
        .optimize = optimize,
        .link_libc = guest,
        .imports = &.{ .{ .name = "scoped", .module = module }, .{ .name = "dispatch", .module = module.import_table.get("dispatch").? } },
    }), .use_llvm = true });
    const options = b.addOptions();
    options.addOption(bool, "guest", guest);
    exe.root_module.addOptions("migration_options", options);
    b.step(b.fmt("{s}-artifact", .{name}), "Install genuine probe I/O migration and thread guard checks").dependOn(&b.addInstallArtifact(exe, .{}).step);
    b.step(b.fmt("test-{s}-audit", .{name}), "Audit final migration fixture and thread Plan ISA boundaries").dependOn(&kernels.auditKernels(b, exe, module).step);
    if (guest) return;
    const run = b.addSystemCommand(&.{"python3"});
    run.addFileArg(b.path("tools/check_thread_migration.py"));
    run.addArg("--artifact");
    run.addFileArg(exe.getEmittedBin());
    run.addArgs(&.{ "--expect-mode", if (target.result.os.tag == .linux) "probe" else "driver", "--output" });
    _ = run.addOutputFileArg("thread_migration.json");
    b.step("test-thread-migration", "Verify real fiber moves, safe fallback and foreign-thread rejection").dependOn(&run.step);
}
