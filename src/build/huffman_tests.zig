const std = @import("std");
const kernels = @import("kernels.zig");

pub const Groups = struct { one: *std.Build.Module, experiment: *std.Build.Module, fixture: *std.Build.Module };
pub fn decoderModule(b: *std.Build, baseline: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const vendor = b.createModule(.{ .root_source_file = b.path("bench/reference/vort_huffman/root.zig"), .target = baseline, .optimize = optimize });
    return b.createModule(.{ .root_source_file = b.path("bench/workloads/huffman.zig"), .target = baseline, .optimize = optimize, .imports = &.{.{ .name = "vort_huffman", .module = vendor }} });
}
pub fn groups(b: *std.Build, dep: *std.Build.Dependency, baseline: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, namespace: []const u8) Groups {
    const huffman = decoderModule(b, baseline, optimize);
    const imports: []const std.Build.Module.Import = &.{.{ .name = "huffman", .module = huffman }};
    const options: kernels.Options = .{ .name = "huffman-single", .namespace = b.fmt("{s}-single", .{namespace}), .source = b.path("bench/comparison/huffman/kernels.zig"), .target = baseline, .optimize = optimize, .imports = imports };
    const signature = fn ([]const u8, []const u8, []const u32, []u8) usize;
    const one = kernels.addKernels(b, dep, options, .{ .huffman = .{ .signature = signature, .cases = .{} } });
    var exploratory = options;
    exploratory.name = "huffman-experiment";
    exploratory.namespace = b.fmt("{s}-experiment", .{namespace});
    const experiment = kernels.addKernels(b, dep, exploratory, .{
        .huffman = .{ .signature = signature, .length_arg = 1, .cases = .{ .{ .profile = .x86_v3 }, .{ .profile = .arm_i8mm } } },
    });
    const fixture = b.createModule(.{ .root_source_file = b.path("bench/comparison/huffman/fixture.zig"), .target = baseline, .optimize = optimize });
    return .{ .one = one, .experiment = experiment, .fixture = fixture };
}

pub fn add(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    var query = target.query;
    query.cpu_model = .baseline;
    query.cpu_features_add = .empty;
    query.cpu_features_sub = .empty;
    const baseline = b.resolveTargetQuery(query);
    const dep = b.allocator.create(std.Build.Dependency) catch @panic("OOM");
    dep.* = .{ .builder = b };
    const group = groups(b, dep, baseline, optimize, "huffman-test");
    const corpus = b.createModule(.{ .root_source_file = b.path("docs/evidence/huffman_corpus/fixture.zig"), .target = baseline, .optimize = optimize });
    const imports: []const std.Build.Module.Import = &.{ .{ .name = "one", .module = group.one }, .{ .name = "experiment", .module = group.experiment }, .{ .name = "fixture", .module = group.fixture }, .{ .name = "corpus", .module = corpus } };
    const tests = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path("tests/huffman.zig"), .target = baseline, .optimize = optimize, .imports = imports }) });
    b.step("test-huffman", "Verify real Huffman decoding and single-version plans").dependOn(&b.addRunArtifact(tests).step);
    b.step("test-huffman-compile", "Compile Huffman contracts without target execution").dependOn(&tests.step);
    const memory = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/huffman_guard_pages.zig"),
        .target = baseline,
        .optimize = optimize,
        .link_libc = true,
        .imports = imports,
    }) });
    b.step("test-huffman-memory", "Verify Huffman metadata streams and writes against inaccessible pages").dependOn(&b.addRunArtifact(memory).step);
    const exe = b.addExecutable(.{ .name = "zev-huffman-audit", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/huffman_audit.zig"),
        .target = baseline,
        .optimize = optimize,
        .imports = imports,
    }) });
    exe.lto = .none;
    b.step("test-huffman-paths", "Run real single-version and exploratory Huffman kernels").dependOn(&b.addRunArtifact(exe).step);
    b.step("test-huffman-audit", "Audit single-version and exploratory Huffman objects and final binary").dependOn(&kernels.auditKernelGroups(b, exe, &.{ group.one, group.experiment }).step);
}
