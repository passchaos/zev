const std = @import("std");
const zev = @import("zev");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const use_zev = b.option(bool, "use-zev", "Use Zev's fixed eight-column lexical kernel") orelse false;
    const observe = b.option(bool, "observe", "Observe calls to the Zev kernel") orelse false;
    if (observe and !use_zev) @panic("observation requires the Zev kernel");
    const options = b.addOptions();
    options.addOption(bool, "use_zev", use_zev);
    options.addOption(bool, "observe", observe);
    const config = options.createModule();
    const hetu = b.createModule(.{
        .root_source_file = b.path("hetu.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "integration_options", .module = config }},
    });
    const main = b.createModule(.{
        .root_source_file = b.path("zev_driver.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "hetu_lexical", .module = hetu },
            .{ .name = "integration_options", .module = config },
        },
    });
    const executable = b.addExecutable(.{ .name = "hetu-lexical", .root_module = main });
    b.installArtifact(executable);
    const tests = b.addTest(.{ .root_module = main, .filters = &.{ "Clef lexical means", "Hetu lexical candidate" } });
    b.step("test-lexical", "Run the pinned Hetu lexical contract tests").dependOn(&b.addRunArtifact(tests).step);
    if (!use_zev) return;

    const dep = b.dependency("zev", .{ .target = target, .optimize = optimize });
    const lexical = b.createModule(.{
        .root_source_file = dep.path("bench/workloads/lexical.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "zev", .module = dep.module("zev") }},
    });
    const group = zev.addKernels(b, dep, .{
        .name = "hetu-lexical",
        .source = b.path("zev_kernels.zig"),
        .target = target,
        .optimize = optimize,
        .mode = .direct,
        .observe_calls = observe,
        .imports = &.{.{ .name = "lexical", .module = lexical }},
    }, .{
        .fixed8 = .{ .signature = fn ([]const u16, []const u32, usize, []f32) usize, .cases = .{} },
    });
    hetu.addImport("zev_lexical", group);
    main.addImport("zev_lexical", group);
    b.step("audit", "Audit the final Hetu lexical consumer").dependOn(&zev.auditKernels(b, executable, group).step);
}
