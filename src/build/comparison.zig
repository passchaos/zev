const std = @import("std");
const kernels = @import("kernels.zig");

pub fn add(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, comptime preferred: ?usize) void {
    @import("huffman_comparison.zig").add(b, target, optimize);
    const highway = b.option([]const u8, "comparison-highway-archive", "Real Highway comparison archive");
    const native_highway = b.option([]const u8, "comparison-highway-native", "Native Highway comparison object");
    const fearless = b.option([]const u8, "comparison-fearless-archive", "Real Fearless comparison archive");
    const lexical_replay = b.option(bool, "comparison-lexical-replay", "Test a fixed-eight-column object over frozen Hetu spans") orelse false;
    @import("crc_comparison.zig").add(b, target, optimize, highway, native_highway, preferred);
    const step = b.step("comparison-artifact", "Install the host-only real-library workload comparison executable");
    if (highway == null or native_highway == null or fearless == null) {
        step.dependOn(&b.addSystemCommand(&.{ "python3", "-c", "raise SystemExit('Use tools/benchmark_workloads.py to supply real Highway/Fearless archives')" }).step);
        b.step("comparison-lexical-artifact", "Install ordered BF16 lexical comparison against real Highway/Fearless").dependOn(&b.addSystemCommand(&.{ "python3", "-c", "raise SystemExit('Use tools/benchmark_workloads.py --workload lexical to supply real Highway/Fearless archives')" }).step);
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
    if (lexical_replay) {
        addLexical(b, dep, baseline, native_target, optimize, native_zev, config, highway.?, native_highway.?, fearless.?, true, preferred);
    } else {
        addLexical(b, dep, baseline, native_target, optimize, native_zev, config, highway.?, native_highway.?, fearless.?, false, null);
    }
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

fn addLexical(b: *std.Build, dep: *std.Build.Dependency, baseline: std.Build.ResolvedTarget, native_target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, native_zev: *std.Build.Module, config: *std.Build.Step.Options, highway: []const u8, native_highway: []const u8, fearless: []const u8, comptime replay: bool, comptime preferred: ?usize) void {
    const signature = fn ([]const u16, []const u32, usize, []f32) usize;
    const declaration = if (replay) .{ .signature = signature, .length_arg = 1, .cases = .{
        .{ .profile = .x86_v3, .entry = "fixed8", .prefer_from = preferred },
        .{ .profile = .arm_i8mm, .entry = "fixed8", .prefer_from = preferred },
    } } else .{ .signature = signature, .cases = .{ .{ .profile = .x86_v3 }, .{ .profile = .arm_i8mm } } };
    config.addOption(bool, "lexical_replay", replay);
    config.addOption(?usize, "lexical_prefer_from", preferred);
    const lexical = b.createModule(.{ .root_source_file = b.path("bench/workloads/lexical.zig"), .target = baseline, .optimize = optimize, .imports = &.{.{ .name = "zev", .module = dep.module("zev") }} });
    const module = kernels.addKernels(b, dep, .{ .name = "comparison-lexical", .source = b.path("bench/comparison/lexical_kernels.zig"), .target = baseline, .optimize = optimize, .imports = &.{.{ .name = "lexical", .module = lexical }} }, .{
        .lexicalMeans = declaration,
        .scalar = .{ .signature = signature, .cases = .{} },
        .fixed8 = .{ .signature = signature, .cases = .{} },
    });
    const native_lexical = b.createModule(.{ .root_source_file = b.path("bench/workloads/lexical.zig"), .target = native_target, .optimize = optimize, .imports = &.{.{ .name = "zev", .module = native_zev }} });
    const native_object = b.addObject(.{ .name = "zev-lexical-native", .root_module = b.createModule(.{
        .root_source_file = b.path("bench/comparison/lexical_native.zig"),
        .target = native_target,
        .optimize = optimize,
        .imports = &.{.{ .name = "lexical", .module = native_lexical }},
    }), .use_llvm = true });
    native_object.lto = .none;
    const exe = b.addExecutable(.{ .name = "zev-lexical-comparison", .root_module = b.createModule(.{
        .root_source_file = b.path("bench/comparison/lexical_main.zig"),
        .target = baseline,
        .optimize = optimize,
        .strip = false,
        .link_libc = true,
        .imports = &.{.{ .name = "text", .module = module }},
    }), .use_llvm = true });
    exe.lto = .none;
    exe.root_module.addOptions("comparison_config", config);
    exe.root_module.addObject(native_object);
    exe.root_module.addObjectFile(.{ .cwd_relative = highway });
    exe.root_module.addObjectFile(.{ .cwd_relative = native_highway });
    exe.root_module.addObjectFile(.{ .cwd_relative = fearless });
    exe.root_module.linkSystemLibrary("c++", .{});
    b.step("comparison-lexical-artifact", "Install ordered BF16 lexical comparison against real Highway/Fearless").dependOn(&b.addInstallArtifact(exe, .{}).step);
    const sizes = b.step("comparison-lexical-size-artifacts", "Install matching direct/runtime lexical consumers for code-size comparison");
    const audit = b.step("comparison-lexical-audit", "Audit isolated Zev lexical direct/runtime consumers without foreign native code");
    for ([_]@import("../dispatch/model.zig").Mode{ .direct, .runtime }) |mode| {
        const sized = kernels.addKernels(b, dep, .{ .name = b.fmt("comparison-lexical-size-{s}", .{@tagName(mode)}), .source = b.path("bench/comparison/lexical_kernels.zig"), .target = baseline, .optimize = optimize, .mode = mode, .imports = &.{.{ .name = "lexical", .module = lexical }} }, .{
            .lexicalMeans = declaration,
        });
        const consumer = b.addExecutable(.{ .name = b.fmt("zev-lexical-size-{s}", .{@tagName(mode)}), .root_module = b.createModule(.{
            .root_source_file = b.path("bench/comparison/lexical_size.zig"),
            .target = baseline,
            .optimize = optimize,
            .strip = false,
            .imports = &.{.{ .name = "text", .module = sized }},
        }), .use_llvm = true });
        consumer.lto = .none;
        sizes.dependOn(&b.addInstallArtifact(consumer, .{}).step);
        audit.dependOn(&kernels.auditKernels(b, consumer, sized).step);
    }
}
