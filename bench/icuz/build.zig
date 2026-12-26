const std = @import("std");
const zev = @import("zev");

const Backend = enum { fixed32, portable, neon };

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const backend = b.option(Backend, "backend", "ICUZ countCodepoints implementation") orelse .fixed32;
    const observe = b.option(bool, "observe", "Verify actual Zev entry calls") orelse false;
    if (observe and backend == .fixed32) @panic("observe requires a Zev backend");
    const options = b.addOptions();
    options.addOption(bool, "regexz_backend", true);
    options.addOption(bool, "use_zev_count", backend != .fixed32);
    options.addOption(bool, "observe_zev_count", observe);
    const build_options = options.createModule();
    const regexz = b.dependency("regexz", .{ .target = target, .optimize = optimize });
    const icuz = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "regexz", .module = regexz.module("regexz") },
            .{ .name = "build_options", .module = build_options },
        },
    });
    const driver = b.createModule(.{
        .root_source_file = b.path("zev_driver.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = target.result.os.tag == .macos,
        .imports = &.{
            .{ .name = "icuz", .module = icuz },
            .{ .name = "build_options", .module = build_options },
        },
    });
    const exe = b.addExecutable(.{ .name = "icuz-count", .root_module = driver });
    b.installArtifact(exe);
    if (backend == .fixed32) return;

    if (backend == .neon and (target.result.cpu.arch != .aarch64 or
        !std.Target.aarch64.featureSetHas(target.result.cpu.features, .neon)))
        @panic("the NEON comparison requires an AArch64 NEON target");
    const dep = b.dependency("zev", .{ .target = target, .optimize = optimize });
    const count = b.createModule(.{
        .root_source_file = dep.path("bench/workloads/count.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "zev", .module = dep.module("zev") }},
    });
    const kernel_options = b.addOptions();
    kernel_options.addOption(bool, "neon", backend == .neon);
    const kernel = zev.addKernels(b, dep, .{
        .name = "icuz-count",
        .source = b.path("zev_kernels.zig"),
        .target = target,
        .optimize = optimize,
        .mode = .direct,
        .observe_calls = observe,
        .imports = &.{
            .{ .name = "count", .module = count },
            .{ .name = "kernel_options", .module = kernel_options.createModule() },
        },
    }, .{ .countCodepoints = .{ .signature = fn ([]const u8) usize, .cases = .{} } });
    icuz.addImport("zev_count", kernel);
    driver.addImport("zev_count", kernel);
    const audit = zev.auditKernels(b, exe, kernel);
    b.step("audit", "Verify final ICUZ executable ISA").dependOn(&audit.step);
}
