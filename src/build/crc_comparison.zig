const std = @import("std");
const kernels = @import("kernels.zig");
const signature = fn (u32, []const u8) u32;
pub fn add(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, highway: ?[]const u8, native_highway: ?[]const u8, comptime preferred: ?usize) void {
    const entries = .{
        .ieee = .{ .signature = signature, .length_arg = 1, .cases = .{ .{ .profile = .x86_vpclmul, .entry = "ieeePclmul", .requires_len = 128, .prefer_from = preferred }, .{ .profile = .x86_pclmul, .entry = "ieeePclmul", .requires_len = 128, .prefer_from = preferred }, .{ .profile = .arm_pmull, .entry = "ieeePmull", .requires_len = 128, .prefer_from = preferred } } },
        .castagnoli = .{ .signature = signature, .length_arg = 1, .cases = .{ .{ .profile = .x86_vpclmul, .entry = "castagnoliPclmul", .requires_len = 128, .prefer_from = preferred }, .{ .profile = .x86_pclmul, .entry = "castagnoliPclmul", .requires_len = 128, .prefer_from = preferred }, .{ .profile = .x86_sse42, .entry = "castagnoliSse42", .prefer_from = preferred }, .{ .profile = .arm_pmull, .entry = "castagnoliPmull", .requires_len = 128, .prefer_from = preferred }, .{ .profile = .arm_crc32, .entry = "castagnoliArm", .prefer_from = preferred } } },
    };
    const vort = b.option([]const u8, "comparison-vort-checksum", "Vort checksum.zig for the frozen CRC replay comparator");
    const step = b.step("comparison-crc-artifact", "Install streaming CRC comparison against real Highway");
    if (highway == null or native_highway == null) {
        step.dependOn(&b.addSystemCommand(&.{ "python3", "-c", "raise SystemExit('Use tools/benchmark_crc.py to supply real Highway archives')" }).step);
        return;
    }
    if (target.result.cpu.arch != b.graph.host.result.cpu.arch or target.result.os.tag != b.graph.host.result.os.tag) std.debug.panic("CRC comparison requires a host target", .{});
    var query = target.query;
    query.cpu_model = .baseline;
    query.cpu_features_add = .empty;
    query.cpu_features_sub = .empty;
    const baseline = b.resolveTargetQuery(query);
    const dep = b.allocator.create(std.Build.Dependency) catch @panic("OOM");
    dep.* = .{ .builder = b };
    const crc = b.createModule(.{ .root_source_file = b.path("bench/workloads/crc.zig"), .target = baseline, .optimize = optimize, .imports = &.{.{ .name = "zev", .module = dep.module("zev") }} });
    const imports: []const std.Build.Module.Import = &.{.{ .name = "crc", .module = crc }};
    const module = kernels.addKernels(b, dep, .{ .name = "comparison-crc", .source = b.path("bench/comparison/crc/kernels.zig"), .target = baseline, .optimize = optimize, .imports = imports }, .{
        .ieee = entries.ieee,
        .castagnoli = entries.castagnoli,
        .scalarIeee = .{ .signature = signature, .cases = .{} },
        .scalarCastagnoli = .{ .signature = signature, .cases = .{} },
    });
    query.cpu_model = .native;
    const native = b.resolveTargetQuery(query);
    const native_zev = b.createModule(.{ .root_source_file = b.path("src/root.zig"), .target = native, .optimize = optimize });
    const native_crc = b.createModule(.{ .root_source_file = b.path("bench/workloads/crc.zig"), .target = native, .optimize = optimize, .imports = &.{.{ .name = "zev", .module = native_zev }} });
    const object = b.addObject(.{ .name = "zev-crc-native", .root_module = b.createModule(.{
        .root_source_file = b.path("bench/comparison/crc/native.zig"),
        .target = native,
        .optimize = optimize,
        .imports = &.{.{ .name = "crc", .module = native_crc }},
    }), .use_llvm = true });
    object.lto = .none;
    const baseline_object = b.addObject(.{ .name = "zev-crc-baseline", .root_module = b.createModule(.{
        .root_source_file = b.path("bench/comparison/crc/object.zig"),
        .target = baseline,
        .optimize = optimize,
        .imports = imports,
    }), .use_llvm = true });
    baseline_object.lto = .none;
    const exe = b.addExecutable(.{ .name = "zev-crc-comparison", .root_module = b.createModule(.{
        .root_source_file = b.path("bench/comparison/crc/main.zig"),
        .target = baseline,
        .optimize = optimize,
        .strip = false,
        .link_libc = true,
        .imports = &.{.{ .name = "text", .module = module }},
    }), .use_llvm = true });
    exe.lto = .none;
    const options = b.addOptions();
    options.addOption(?usize, "prefer_from", preferred);
    options.addOption(bool, "has_vort", vort != null);
    if (vort) |path| {
        const checksum = b.createModule(.{ .root_source_file = .{ .cwd_relative = path }, .target = native, .optimize = optimize });
        object.root_module.addImport("vort_checksum", checksum);
    }
    object.root_module.addOptions("comparison_config", options);
    options.addOption([]const u8, "baseline_cpu", baseline.result.cpu.model.name);
    options.addOption([]const u8, "native_cpu", native.result.cpu.model.name);
    var features: std.ArrayList([]const u8) = .empty;
    for (native.result.cpu.arch.allFeaturesList(), 0..) |feature, i| if (native.result.cpu.features.isEnabled(@intCast(i))) {
        features.append(b.allocator, feature.name) catch @panic("OOM");
    };
    options.addOption([]const []const u8, "native_features", features.items);
    exe.root_module.addOptions("comparison_config", options);
    exe.root_module.addObject(object);
    exe.root_module.addObject(baseline_object);
    exe.root_module.addObjectFile(.{ .cwd_relative = highway.? });
    exe.root_module.addObjectFile(.{ .cwd_relative = native_highway.? });
    exe.root_module.linkSystemLibrary("c++", .{});
    step.dependOn(&b.addInstallArtifact(exe, .{}).step);
    const sizes = b.step("comparison-crc-size-artifacts", "Install direct/auto CRC consumers");
    const audit = b.step("comparison-crc-audit", "Audit isolated CRC consumers without foreign native code");
    for ([_]@import("../dispatch/model.zig").Mode{ .direct, .auto }) |mode| {
        const sized = kernels.addKernels(b, dep, .{ .name = b.fmt("crc-size-{s}", .{@tagName(mode)}), .source = b.path("bench/comparison/crc/kernels.zig"), .target = baseline, .optimize = optimize, .mode = mode, .imports = imports }, entries);
        const consumer = b.addExecutable(.{ .name = b.fmt("zev-crc-size-{s}", .{@tagName(mode)}), .root_module = b.createModule(.{
            .root_source_file = b.path("bench/comparison/crc/size.zig"),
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
