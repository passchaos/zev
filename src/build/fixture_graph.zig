const std = @import("std");

/// A matching parent deliberately contains a mismatching transitive leaf.
/// Both baseline reuse and variant cloning must retarget the entire graph.
pub fn helper(b: *std.Build, dep: *std.Build.Dependency, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    var query = target.query;
    query.cpu_model = .baseline;
    query.cpu_features_add = switch (target.result.cpu.arch) {
        .x86_64 => std.Target.x86.featureSet(&.{.avx2}),
        .aarch64 => std.Target.aarch64.featureSet(&.{.i8mm}),
        else => .empty,
    };
    query.cpu_features_sub = .empty;
    const leaf = b.createModule(.{ .root_source_file = b.path("tests/kernels/feature_leaf.zig"), .target = b.resolveTargetQuery(query), .optimize = if (optimize == .Debug) .ReleaseFast else .Debug });
    return b.createModule(.{ .root_source_file = b.path("tests/kernels/helper.zig"), .target = target, .optimize = optimize, .imports = &.{ .{ .name = "zev", .module = dep.module("zev") }, .{ .name = "feature_leaf", .module = leaf } } });
}
