const std = @import("std");
const kernels = @import("kernels.zig");

pub fn add(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, comptime preferred: ?usize) void {
    const highway = b.option([]const u8, "comparison-highway-archive", "Real Highway comparison archive");
    const native_highway = b.option([]const u8, "comparison-highway-native", "Native Highway comparison object");
    const fearless = b.option([]const u8, "comparison-fearless-archive", "Real Fearless comparison archive");
    const step = b.step("comparison-artifact", "Install the host-only real-library workload comparison executable");
    if (highway == null or native_highway == null or fearless == null) {
        step.dependOn(&b.addSystemCommand(&.{ "python3", "-c", "raise SystemExit('Use tools/benchmark_workloads.py to supply real Highway/Fearless archives')" }).step);
        return;
    }
    if (target.result.cpu.arch != b.graph.host.result.cpu.arch or target.result.os.tag != b.graph.host.result.os.tag)
        std.debug.panic("comparison-artifact requires a host target", .{});
    var query = target.query;
    query.cpu_model = .baseline;
    query.cpu_features_add = .empty;
    query.cpu_features_sub = .empty;
    const baseline = b.resolveTargetQuery(query);
    const dep = b.allocator.create(std.Build.Dependency) catch @panic("OOM");
    dep.* = .{ .builder = b };
    const counter = b.createModule(.{ .root_source_file = b.path("bench/workloads/count.zig"), .target = baseline, .optimize = optimize, .imports = &.{.{ .name = "zev", .module = dep.module("zev") }} });
    const text = kernels.addKernels(b, dep, .{ .name = "comparison", .source = b.path("bench/comparison/kernels.zig"), .target = baseline, .optimize = optimize, .imports = &.{.{ .name = "counter", .module = counter }} }, .{
        .countStarts = .{ .signature = fn ([]const u8) usize, .length_arg = 0, .cases = .{
            .{ .profile = .x86_v3, .prefer_from = preferred }, .{ .profile = .arm_neon, .entry = "countOptimized", .prefer_from = preferred },
        } },
        .scalarCount = .{ .signature = fn ([]const u8) usize, .cases = .{} },
        .fixed32 = .{ .signature = fn ([]const u8) usize, .cases = .{} },
    });
    query.cpu_model = .native;
    const native_target = b.resolveTargetQuery(query);
    const native_zev = b.createModule(.{ .root_source_file = b.path("src/root.zig"), .target = native_target, .optimize = optimize });
    const native_counter = b.createModule(.{ .root_source_file = b.path("bench/workloads/count.zig"), .target = native_target, .optimize = optimize, .imports = &.{.{ .name = "zev", .module = native_zev }} });
    const native_object = b.addObject(.{ .name = "zev-comparison-native", .root_module = b.createModule(.{
        .root_source_file = b.path("bench/comparison/native.zig"),
        .target = native_target,
        .optimize = optimize,
        .imports = &.{.{ .name = "counter", .module = native_counter }},
    }), .use_llvm = true });
    native_object.lto = .none;
    const exe = b.addExecutable(.{ .name = "zev-workload-comparison", .root_module = b.createModule(.{
        .root_source_file = b.path("bench/comparison/main.zig"),
        .target = baseline,
        .optimize = optimize,
        .strip = false,
        .link_libc = true,
        .imports = &.{.{ .name = "text", .module = text }},
    }), .use_llvm = true });
    exe.lto = .none;
    const config = b.addOptions();
    config.addOption([]const u8, "baseline_cpu", baseline.result.cpu.model.name);
    config.addOption([]const u8, "native_cpu", native_target.result.cpu.model.name);
    config.addOption(?usize, "prefer_from", preferred);
    var features: std.ArrayList([]const u8) = .empty;
    for (native_target.result.cpu.arch.allFeaturesList(), 0..) |feature, i| if (native_target.result.cpu.features.isEnabled(@intCast(i))) {
        features.append(b.allocator, feature.name) catch @panic("OOM");
    };
    config.addOption([]const []const u8, "native_features", features.items);
    exe.root_module.addOptions("comparison_config", config);
    exe.root_module.addObject(native_object);
    exe.root_module.addObjectFile(.{ .cwd_relative = highway.? });
    exe.root_module.addObjectFile(.{ .cwd_relative = native_highway.? });
    exe.root_module.addObjectFile(.{ .cwd_relative = fearless.? });
    exe.root_module.linkSystemLibrary("c++", .{});
    step.dependOn(&b.addInstallArtifact(exe, .{}).step);
    const sizes = b.step("comparison-size-artifacts", "Install matching direct/runtime consumers for code-size comparison");
    for ([_]@import("../dispatch/model.zig").Mode{ .direct, .runtime }) |mode| {
        const sized = kernels.addKernels(b, dep, .{ .name = b.fmt("comparison-size-{s}", .{@tagName(mode)}), .source = b.path("bench/comparison/kernels.zig"), .target = baseline, .optimize = optimize, .mode = mode, .imports = &.{.{ .name = "counter", .module = counter }} }, .{
            .countStarts = .{ .signature = fn ([]const u8) usize, .cases = .{ .{ .profile = .x86_v3 }, .{ .profile = .arm_neon, .entry = "countOptimized" } } },
        });
        const consumer = b.addExecutable(.{ .name = b.fmt("zev-size-{s}", .{@tagName(mode)}), .root_module = b.createModule(.{
            .root_source_file = b.path("bench/comparison/size.zig"),
            .target = baseline,
            .optimize = optimize,
            .strip = false,
            .imports = &.{.{ .name = "text", .module = sized }},
        }), .use_llvm = true });
        consumer.lto = .none;
        sizes.dependOn(&b.addInstallArtifact(consumer, .{}).step);
    }
}
