const std = @import("std");
const kernels = @import("kernels.zig");

pub fn add(b: *std.Build, optimize: std.builtin.OptimizeMode) void {
    const target = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .linux, .abi = .musl, .cpu_model = .baseline });
    const dep = b.allocator.create(std.Build.Dependency) catch @panic("OOM");
    dep.* = .{ .builder = b };
    const module = kernels.addKernels(b, dep, .{ .name = "sve-byte-count", .source = b.path("tests/sve/kernels.zig"), .target = target, .optimize = optimize, .observe_calls = true, .object_backend = .llvm }, .{
        .countStarts = .{ .signature = fn ([]const u8) usize, .length_arg = 0, .cases = .{.{ .profile = .arm_sve, .entry = "countStartsSve" }} },
    });
    const exe = b.addExecutable(.{ .name = "zev-sve-execution", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/sve/consumer.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "sve_count", .module = module }},
    }) });
    exe.lto = .none;
    b.step("sve-execution-artifact", "Install actual-lane SVE and baseline/forced/protected-tail behavior checks").dependOn(&b.addInstallArtifact(exe, .{}).step);
    b.step("sve-execution-audit", "Audit SVE object and final baseline isolation").dependOn(&kernels.auditKernels(b, exe, module).step);
    const command = b.addSystemCommand(&.{"python3"});
    command.addFileArg(b.path("tools/check_sve_execution.py"));
    command.addArg("--artifact");
    command.addFileArg(exe.getEmittedBin());
    command.addArg("--output");
    _ = command.addOutputFileArg("sve_execution.json");
    b.step("test-sve-execution", "Execute SVE at multiple actual vector lengths and reject absent capability").dependOn(&command.step);

    const negative = b.step("test-sve-negative", "Reject SVE instructions without the compiled architecture, feature or LLVM backend");
    for (0..3) |case| {
        const invalid = b.resolveTargetQuery(.{
            .cpu_arch = if (case == 0) .x86_64 else .aarch64,
            .os_tag = .linux,
            .abi = .musl,
            .cpu_model = .baseline,
            .cpu_features_add = if (case == 2) std.Target.aarch64.featureSet(&.{.sve}) else .empty,
        });
        const lib = b.createModule(.{ .root_source_file = b.path("src/root.zig"), .target = invalid, .optimize = optimize });
        const object = b.addObject(.{ .name = b.fmt("sve-negative-{d}", .{case}), .root_module = b.createModule(.{
            .root_source_file = b.path("tests/sve/negative.zig"),
            .target = invalid,
            .optimize = optimize,
            .imports = &.{.{ .name = "zev", .module = lib }},
        }) });
        if (case == 2) object.use_llvm = false;
        object.expect_errors = .{ .contains = if (case == 2) "zev SVE byte count requires the stock LLVM backend (-fllvm)" else "zev SVE byte count requires an aarch64 object compiled with sve" };
        negative.dependOn(&object.step);
    }
}
