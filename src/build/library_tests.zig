const std = @import("std");
const kernels = @import("kernels.zig");

pub fn add(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const collision = b.option(bool, "static-collision", "Exercise duplicate namespace link rejection") orelse false;
    const dep = b.allocator.create(std.Build.Dependency) catch @panic("OOM");
    dep.* = .{ .builder = b };
    var query = target.query;
    query.cpu_model = .baseline;
    query.cpu_features_add = .empty;
    query.cpu_features_sub = .empty;
    const baseline = b.resolveTargetQuery(query);
    const helper = b.createModule(.{ .root_source_file = b.path("tests/kernels/helper.zig"), .target = baseline, .optimize = optimize, .imports = &.{.{ .name = "zev", .module = dep.module("zev") }} });
    const executable = b.addExecutable(.{ .name = "zev-static-kernel-consumer", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/kernels/library_consumer.zig"),
        .target = baseline,
        .optimize = optimize,
    }) });
    var modules: std.ArrayList(*std.Build.Module) = .empty;
    for ([_][]const u8{ "a", "b" }) |suffix| {
        const text = kernels.addKernels(b, dep, .{ .name = "library", .namespace = if (collision) "static-collision" else b.fmt("static-{s}", .{suffix}), .source = b.path("tests/kernels/source.zig"), .target = baseline, .optimize = optimize, .imports = &.{.{ .name = "helper", .module = helper }} }, .{
            .countStarts = .{ .signature = fn ([]const u8) usize, .length_arg = 0, .cases = .{
                .{ .profile = .x86_v3, .prefer_from = 64 }, .{ .profile = .arm_i8mm, .prefer_from = 64 },
            } },
        });
        const options = b.addOptions();
        options.addOption([]const u8, "entry_symbol", b.fmt("kernel_library_{s}", .{suffix}));
        options.addOption([]const u8, "id_symbol", b.fmt("kernel_library_{s}_id", .{suffix}));
        const root = b.createModule(.{ .root_source_file = b.path("tests/kernels/library.zig"), .target = baseline, .optimize = optimize, .imports = &.{.{ .name = "text", .module = text }} });
        root.addOptions("library_config", options);
        const library = b.addLibrary(.{ .name = b.fmt("zev-kernel-lib-{s}", .{suffix}), .linkage = .static, .root_module = root });
        executable.root_module.linkLibrary(library);
        modules.append(b.allocator, text) catch @panic("OOM");
    }
    const run_step = b.step("test-kernels-static", "Run two independently embedded static kernel libraries");
    const collision_step = b.step("test-kernels-static-negative", "Reject duplicate namespaces across static libraries");
    collision_step.dependOn(&b.addSystemCommand(&.{ "python3", "tools/check_static_collision.py", "--zig", b.graph.zig_exe }).step);
    run_step.dependOn(&b.addRunArtifact(executable).step);
    const compile_step = b.step("test-kernels-static-compile", "Compile and link static kernel library instances");
    compile_step.dependOn(&executable.step);
    const audit_step = b.step("test-kernels-static-audit", "Audit both static kernel libraries in the final executable");
    audit_step.dependOn(&kernels.auditKernelGroups(b, executable, modules.items).step);
}
