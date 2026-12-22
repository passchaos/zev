const std = @import("std");
const kernels = @import("kernels.zig");

pub fn add(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    @import("library_tests.zig").add(b, target, optimize);
    @import("workload_tests.zig").add(b, target, optimize);
    @import("huffman_tests.zig").add(b, target, optimize);
    @import("restricted_tests.zig").add(b, optimize);
    @import("backend_tests.zig").add(b, target, optimize);
    @import("profile_tests.zig").add(b, optimize);
    @import("arm_linux_tests.zig").add(b, optimize);
    @import("scalar_abi_tests.zig").add(b, target, optimize);
    @import("hotpath_tests.zig").add(b, target, optimize);
    @import("sve_tests.zig").add(b, optimize);
    @import("rvv_tests.zig").add(b, optimize);
    @import("thread_tests.zig").add(b, target, optimize);
    @import("migration_tests.zig").add(b, target, optimize);
    const dep = b.allocator.create(std.Build.Dependency) catch @panic("OOM");
    dep.* = .{ .builder = b };
    const helper = @import("fixture_graph.zig").helper(b, dep, target, optimize);
    const api = .{
        .countStarts = .{ .signature = fn ([]const u8) usize, .length_arg = 0, .cases = .{
            .{ .profile = .x86_v3, .prefer_from = 64 }, .{ .profile = .arm_i8mm, .prefer_from = 64 },
        } },
        .satAdd = fn ([]const u8, []const u8, []u8) usize,
        .empty = fn () usize,
        .fill = fn ([]u16, u16) void,
        .size = fn (usize) isize,
        .copyNoAlias = fn (noalias []const u8, noalias []u8) usize,
        .restrictedCount = .{ .signature = fn ([]const u8) usize, .length_arg = 0, .cases = .{
            .{ .profile = .x86_v3, .entry = "restrictedCountSpecialized", .requires_len = 128, .prefer_from = 512 },
            .{ .profile = .arm_i8mm, .entry = "restrictedCountSpecialized", .requires_len = 128, .prefer_from = 512 },
        } },
    };
    const step = b.step("test-kernels", "Run generated kernel consumers in direct and runtime modes");
    const package_step = b.step("test-kernels-package", "Verify independent package usage and invalid build configurations");
    const release_compile_step = b.step("check-release-tools-compile", "Compile release tools without running foreign binaries");
    const release_options = b.addOptions();
    release_options.addOption([]const u8, "version", "0.1.0");
    const release_mod = b.createModule(.{ .root_source_file = b.path("tools/check_release_tag.zig"), .target = target, .optimize = optimize, .imports = &.{.{ .name = "zev", .module = dep.module("zev") }} });
    release_mod.addOptions("release_options", release_options);
    const release = b.addExecutable(.{ .name = "release-tool-compile", .root_module = release_mod });
    const signed_release = b.addExecutable(.{ .name = "signed-tool-compile", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/check_signed_tag.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    release_compile_step.dependOn(&release.step);
    release_compile_step.dependOn(&signed_release.step);
    const package_check = b.addSystemCommand(&.{ "python3", "tools/check_kernel_package.py", "--zig", b.graph.zig_exe, "--repo", b.build_root.path orelse "." });
    package_step.dependOn(&package_check.step);
    const archive_step = b.step("test-kernels-archive", "Fetch a source archive and run isolated native, baseline and withdrawn consumers");
    const archive_check = b.addSystemCommand(&.{ "python3", "tools/check_archive_package.py", "--zig", b.graph.zig_exe, "--repo", b.build_root.path orelse "." });
    archive_check.setCwd(b.path("."));
    archive_step.dependOn(&archive_check.step);
    const compile_step = b.step("test-kernels-compile", "Compile and link generated kernels without running target code");
    const audit_step = b.step("test-kernels-audit", "Audit object and final artifact ISA requirements");
    const artifacts_step = b.step("kernel-audit-artifacts", "Install kernel audit executables");
    const dispatch = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/dispatch/tests.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    const dispatch_step = b.step("test-dispatch", "Verify pure selection boundaries and real probe snapshots");
    dispatch_step.dependOn(&b.addRunArtifact(dispatch).step);
    const negative_step = b.step("test-kernels-negative", "Reject unsupported ABI signatures and target-side mismatches");
    const raw = b.addObject(.{ .name = "unsafe-transitive-import-graph", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/kernels/source.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "zev", .module = dep.module("zev") }, .{ .name = "helper", .module = helper } },
    }) });
    raw.expect_errors = .{ .contains = "transitive kernel dependency was compiled for another target or optimization mode" };
    b.step("test-kernels-import-graph-negative", "Reject raw reuse of a mismatching transitive dependency").dependOn(&raw.step);
    const abi_module = b.createModule(.{ .root_source_file = b.path("src/build/abi.zig"), .target = target, .optimize = optimize });
    const failures = [_][]const u8{
        "zev manifest return must be void or a standard scalar",
        "zev manifest parameters must be standard scalars or scalar slices",
        "zev manifest return must be void or a standard scalar",
        "zev manifest requires ordinary contiguous scalar slices with default alignment",
        "zev manifest requires ordinary contiguous scalar slices with default alignment",
        "zev manifest requires ordinary contiguous scalar slices with default alignment",
        "zev manifest parameters must be standard scalars or scalar slices",
        "zev manifest requires ordinary contiguous scalar slices with default alignment",
        "zev manifest rejects generic and variadic functions",
        "zev manifest rejects generic and variadic functions",
        "zev manifest parameters must be standard scalars or scalar slices",
        "zev manifest return must be void or a standard scalar",
        "zev manifest parameters must be standard scalars or scalar slices",
    };
    for (failures, 0..) |failure, i| {
        const config = b.addOptions();
        config.addOption(usize, "case", i);
        const mod = b.createModule(.{ .root_source_file = b.path("tests/kernels/negative_abi.zig"), .target = target, .optimize = optimize, .imports = &.{.{ .name = "abi", .module = abi_module }} });
        mod.addOptions("config", config);
        const obj = b.addObject(.{ .name = b.fmt("abi-negative-{d}", .{i}), .root_module = mod });
        obj.expect_errors = .{ .contains = failure };
        negative_step.dependOn(&obj.step);
    }
    const sources = [_]struct { file: []const u8, error_message: []const u8 }{
        .{ .file = "wrong_source.zig", .error_message = "zev countStarts/base: expected fn ([]const u8) usize, found fn ([]const u16) usize" },
        .{ .file = "missing_source.zig", .error_message = "zev countStarts/base: missing entry countStarts" },
    };
    for (sources, 0..) |bad, i| {
        const module = kernels.addKernels(b, dep, .{ .name = b.fmt("source-negative-{d}", .{i}), .source = b.path(b.fmt("tests/kernels/{s}", .{bad.file})), .target = target, .optimize = optimize, .mode = .direct }, .{ .countStarts = fn ([]const u8) usize });
        const obj = kernels.validationArtifact(b, module);
        obj.expect_errors = .{ .contains = bad.error_message };
        negative_step.dependOn(&obj.step);
    }
    var base_query = target.query;
    base_query.cpu_model = .baseline;
    base_query.cpu_features_add = .empty;
    base_query.cpu_features_sub = .empty;
    const baseline = b.resolveTargetQuery(base_query);
    if (baseline.result.cpu.arch == .x86_64 and (baseline.result.os.tag == .freebsd or baseline.result.os.tag == .linux))
        @import("direct_tests.zig").add(b, dep, baseline, optimize);
    for ([_]std.Build.ResolvedTarget{ target, baseline }, 0..) |resolved, i| {
        const generated = kernels.addKernels(b, dep, .{ .name = b.fmt("consumer-{d}", .{i}), .source = b.path("tests/kernels/source.zig"), .target = resolved, .optimize = optimize, .observe_calls = true, .imports = &.{.{ .name = "helper", .module = helper }} }, api);
        const consumer = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path("tests/kernels/consumer.zig"),
            .target = resolved,
            .optimize = optimize,
            .imports = &.{.{ .name = "text", .module = generated }},
        }) });
        step.dependOn(&b.addRunArtifact(consumer).step);
        compile_step.dependOn(&consumer.step);
        const exe = b.addExecutable(.{ .name = b.fmt("zev-kernel-audit-{d}", .{i}), .root_module = b.createModule(.{
            .root_source_file = b.path("tests/kernels/audit_main.zig"),
            .target = resolved,
            .optimize = optimize,
            .imports = &.{.{ .name = "text", .module = generated }},
        }) });
        artifacts_step.dependOn(&b.addInstallArtifact(exe, .{}).step);
        audit_step.dependOn(&kernels.auditKernels(b, exe, generated).step);
    }
}
