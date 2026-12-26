const std = @import("std");
const kernels = @import("kernels.zig");

pub fn add(b: *std.Build, optimize: std.builtin.OptimizeMode) void {
    const target = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .musl, .cpu_model = .baseline });
    const dep = b.allocator.create(std.Build.Dependency) catch @panic("OOM");
    dep.* = .{ .builder = b };
    const module = kernels.addKernels(b, dep, .{ .name = "restricted-workloads", .source = b.path("bench/workloads/kernels.zig"), .target = target, .optimize = optimize, .observe_calls = true }, .{
        .countStarts = .{ .signature = fn ([]const u8) usize, .length_arg = 0, .cases = .{.{ .profile = .x86_v3 }} },
        .ieee = .{ .signature = fn (u32, []const u8) u32, .length_arg = 1, .cases = .{ .{ .profile = .x86_vpclmul, .entry = "ieeePclmul", .requires_len = 128 }, .{ .profile = .x86_pclmul, .entry = "ieeePclmul", .requires_len = 128 } } },
        .castagnoli = .{ .signature = fn (u32, []const u8) u32, .length_arg = 1, .cases = .{.{ .profile = .x86_sse42, .entry = "castagnoliSse42" }} },
    });
    const exe = b.addExecutable(.{ .name = "zev-restricted-execution", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/restricted_execution.zig"),
        .target = target,
        .optimize = optimize,
        .strip = false,
        .imports = &.{.{ .name = "workloads", .module = module }},
    }) });
    exe.lto = .none;
    b.step("restricted-execution-artifact", "Install a baseline Linux binary for native and CPU-limited execution").dependOn(&b.addInstallArtifact(exe, .{}).step);
    b.step("restricted-execution-audit", "Audit baseline and extra ISA in the CPU-limited execution artifact").dependOn(&kernels.auditKernels(b, exe, module).step);
}
