const std = @import("std");
const kernels = @import("kernels.zig");
const backend = @import("backend.zig");

pub fn add(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const choice = b.option(backend.Choice, "test-object-backend", "Backend for the metadata test's specialized object") orelse .llvm;
    const consumer_choice = b.option(backend.Choice, "test-consumer-backend", "Backend for the object test's baseline consuming artifact") orelse .default;
    const function_sections = b.option(bool, "test-function-sections", "Emit individual function sections for the backend consumer") orelse false;
    var query = target.query;
    query.cpu_model = .baseline;
    query.cpu_features_add = .empty;
    query.cpu_features_sub = .empty;
    const baseline = b.resolveTargetQuery(query);
    const dep = b.allocator.create(std.Build.Dependency) catch @panic("OOM");
    dep.* = .{ .builder = b };
    const metadata = kernels.addKernels(b, dep, .{ .name = "backend-metadata", .source = b.path("tests/kernels/backend_source.zig"), .target = baseline, .optimize = optimize, .object_backend = choice }, .{
        .backendTag = .{ .signature = fn () u32, .cases = .{ .{ .profile = .x86_v3 }, .{ .profile = .arm_i8mm } } },
    });
    const bytes = kernels.addKernels(b, dep, .{ .name = "backend-packed", .source = b.path("tests/kernels/backend_source.zig"), .target = baseline, .optimize = optimize, .object_backend = .llvm, .observe_calls = true }, .{
        .mapBytes = .{ .signature = fn ([]const u8, []u8) usize, .length_arg = 0, .cases = .{ .{ .profile = .x86_v3, .entry = "mapBytesSpecialized" }, .{ .profile = .arm_i8mm, .entry = "mapBytesSpecialized" } } },
    });
    const exe = b.addExecutable(.{ .name = "zev-object-backends", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/kernels/backend_consumer.zig"),
        .target = baseline,
        .optimize = optimize,
        .imports = &.{ .{ .name = "metadata", .module = metadata }, .{ .name = "bytes", .module = bytes } },
    }) });
    exe.lto = .none;
    backend.apply(exe, consumer_choice);
    exe.link_function_sections = function_sections;
    if (function_sections) exe.link_gc_sections = true;
    b.step("test-object-backends", "Execute generated object backend metadata and direct packed instructions").dependOn(&b.addRunArtifact(exe).step);
    b.step("test-object-backends-compile", "Compile generated object backend contracts without executing target code").dependOn(&exe.step);
    b.step("object-backends-artifact", "Install object backend consumers for target inspection").dependOn(&b.addInstallArtifact(exe, .{}).step);
    b.step("test-object-backends-audit", "Audit both compiler backend groups and the final artifact").dependOn(&kernels.auditKernelGroups(b, exe, &.{ metadata, bytes }).step);
}
