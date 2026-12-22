const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const regexz = b.dependency("regexz", .{ .target = target, .optimize = optimize });
    const options = b.addOptions();
    options.addOption(bool, "regexz_backend", true);

    const zev = b.createModule(.{
        .root_source_file = b.path("../zev/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const count_workload = b.createModule(.{
        .root_source_file = b.path("../zev/count_workload.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "zev", .module = zev }},
    });
    const trial = b.createModule(.{
        .root_source_file = b.path("count_trial.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "count_workload", .module = count_workload }},
    });
    const icuz = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "regexz", .module = regexz.module("regexz") },
            .{ .name = "build_options", .module = options.createModule() },
            .{ .name = "count_trial", .module = trial },
        },
    });
    const driver = b.createModule(.{
        .root_source_file = b.path("zev_driver.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "icuz", .module = icuz },
            .{ .name = "count_trial", .module = trial },
        },
    });
    b.installArtifact(b.addExecutable(.{ .name = "icuz-count", .root_module = driver }));
}
