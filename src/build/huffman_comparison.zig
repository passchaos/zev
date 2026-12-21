const std = @import("std");
const tests = @import("huffman_tests.zig");
pub fn add(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const step = b.step("comparison-huffman-artifact", "Install real Huffman single-version and exploratory comparison");
    if (target.result.cpu.arch != b.graph.host.result.cpu.arch or target.result.os.tag != b.graph.host.result.os.tag) {
        step.dependOn(&b.addSystemCommand(&.{ "python3", "-c", "raise SystemExit('Huffman comparison requires a host target')" }).step);
        return;
    }
    var query = target.query;
    query.cpu_model = .baseline;
    query.cpu_features_add = .empty;
    query.cpu_features_sub = .empty;
    const baseline = b.resolveTargetQuery(query);
    const dep = b.allocator.create(std.Build.Dependency) catch @panic("OOM");
    dep.* = .{ .builder = b };
    const group = tests.groups(b, dep, baseline, optimize, "huffman-comparison");
    const decoder = tests.decoderModule(b, baseline, optimize);
    const corpus = b.createModule(.{ .root_source_file = b.path("docs/evidence/huffman_corpus/fixture.zig"), .target = baseline, .optimize = optimize });
    const base_object = b.addObject(.{ .name = "huffman-comparison-base", .root_module = b.createModule(.{
        .root_source_file = b.path("bench/comparison/huffman/object.zig"),
        .target = baseline,
        .optimize = optimize,
        .imports = &.{.{ .name = "huffman", .module = decoder }},
    }), .use_llvm = true });
    base_object.lto = .none;
    query.cpu_model = .native;
    const native = b.resolveTargetQuery(query);
    const native_decoder = tests.decoderModule(b, native, optimize);
    const native_object = b.addObject(.{ .name = "huffman-comparison-native", .root_module = b.createModule(.{
        .root_source_file = b.path("bench/comparison/huffman/native.zig"),
        .target = native,
        .optimize = optimize,
        .imports = &.{.{ .name = "huffman", .module = native_decoder }},
    }), .use_llvm = true });
    native_object.lto = .none;
    const exe = b.addExecutable(.{ .name = "zev-huffman-comparison", .root_module = b.createModule(.{
        .root_source_file = b.path("bench/comparison/huffman/main.zig"),
        .target = baseline,
        .optimize = optimize,
        .strip = false,
        .imports = &.{ .{ .name = "one", .module = group.one }, .{ .name = "experiment", .module = group.experiment }, .{ .name = "fixture", .module = group.fixture }, .{ .name = "corpus", .module = corpus } },
    }), .use_llvm = true });
    exe.lto = .none;
    const options = b.addOptions();
    options.addOption([]const u8, "baseline_cpu", baseline.result.cpu.model.name);
    options.addOption([]const u8, "native_cpu", native.result.cpu.model.name);
    var features: std.ArrayList([]const u8) = .empty;
    for (native.result.cpu.arch.allFeaturesList(), 0..) |feature, i| if (native.result.cpu.features.isEnabled(@intCast(i))) {
        features.append(b.allocator, feature.name) catch @panic("OOM");
    };
    options.addOption([]const []const u8, "native_features", features.items);
    exe.root_module.addOptions("comparison_config", options);
    exe.root_module.addObject(base_object);
    exe.root_module.addObject(native_object);
    step.dependOn(&b.addInstallArtifact(exe, .{}).step);
}
