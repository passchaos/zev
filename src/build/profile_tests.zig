const std = @import("std");
const kernels = @import("kernels.zig");

pub fn add(b: *std.Build, optimize: std.builtin.OptimizeMode) void {
    const target = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .musl, .cpu_model = .baseline });
    const dep = b.allocator.create(std.Build.Dependency) catch @panic("OOM");
    dep.* = .{ .builder = b };
    const module = kernels.addKernels(b, dep, .{ .name = "x86-profile-matrix", .source = b.path("tests/profile_kernels.zig"), .target = target, .optimize = optimize, .observe_calls = true, .object_backend = .llvm }, .{
        .countStarts = .{ .signature = fn ([]const u8) usize, .length_arg = 0, .cases = .{ .{ .profile = .x86_v4_vpopcntdq }, .{ .profile = .x86_v4 }, .{ .profile = .x86_v3 }, .{ .profile = .x86_v2 } } },
        .countBits = .{ .signature = fn ([]const u64) u64, .length_arg = 0, .cases = .{ .{ .profile = .x86_v4_vpopcntdq }, .{ .profile = .x86_v4 }, .{ .profile = .x86_v3 }, .{ .profile = .x86_v2 } } },
    });
    const exe = b.addExecutable(.{ .name = "zev-profile-execution", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/profile_execution.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "profiles", .module = module }},
    }) });
    exe.lto = .none;
    b.step("profile-execution-artifact", "Install baseline/v2/v3/v4/vpopcnt profile behavior tests").dependOn(&b.addInstallArtifact(exe, .{}).step);
    b.step("profile-execution-audit", "Audit independent x86 profiles and final execution artifact").dependOn(&kernels.auditKernels(b, exe, module).step);
}
