const std = @import("std");
const kernels = @import("kernels.zig");

pub fn add(b: *std.Build, optimize: std.builtin.OptimizeMode) void {
    const target = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .linux, .abi = .musl, .cpu_model = .baseline });
    const dep = b.allocator.create(std.Build.Dependency) catch @panic("OOM");
    dep.* = .{ .builder = b };
    const module = kernels.addKernels(b, dep, .{ .name = "arm-linux-hwcaps", .source = b.path("bench/workloads/kernels.zig"), .target = target, .optimize = optimize, .observe_calls = true, .object_backend = .llvm }, .{
        .ieee = .{ .signature = fn (u32, []const u8) u32, .length_arg = 1, .cases = .{.{ .profile = .arm_pmull, .entry = "ieeePmull", .requires_len = 128 }} },
        .castagnoli = .{ .signature = fn (u32, []const u8) u32, .length_arg = 1, .cases = .{ .{ .profile = .arm_crc32, .entry = "castagnoliArm" }, .{ .profile = .arm_pmull, .entry = "castagnoliPmull", .requires_len = 128 } } },
    });
    const exe = b.addExecutable(.{ .name = "zev-arm-linux-execution", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/arm_linux_execution.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "arm_linux", .module = module }},
    }) });
    exe.lto = .none;
    b.step("arm-linux-execution-artifact", "Install real Linux AArch64 HWCAP and CRC behavior validation").dependOn(&b.addInstallArtifact(exe, .{}).step);
    b.step("arm-linux-execution-audit", "Audit the AArch64 Linux baseline and PMULL/CRC objects").dependOn(&kernels.auditKernels(b, exe, module).step);
}
