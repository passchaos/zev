const std = @import("std");
const zev = @import("zev");

const Backend = enum { original, pmull, pclmul };

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const backend = b.option(Backend, "backend", "CRC backend in the Vort source snapshot") orelse .original;
    const observe = b.option(bool, "observe", "Observe actual CRC entry calls") orelse false;
    const use_zev = backend != .original;
    const options = b.addOptions();
    options.addOption(bool, "use_zev_crc", use_zev);
    options.addOption(bool, "observe_crc", observe);
    if (observe and !use_zev) @panic("observe requires a Zev CRC backend");
    const config = options.createModule();
    const vort = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "integration_options", .module = config }},
    });
    const driver = b.createModule(.{
        .root_source_file = b.path("zev_driver.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "vort", .module = vort },
            .{ .name = "integration_options", .module = config },
        },
    });
    const exe = b.addExecutable(.{ .name = "zev-vort-formats", .root_module = driver });
    b.installArtifact(exe);
    if (!use_zev) return;
    const supported = target.result.cpu.arch.endian() == .little and switch (target.result.cpu.arch) {
        .aarch64 => backend == .pmull and std.Target.aarch64.featureSetHas(target.result.cpu.features, .aes),
        .x86_64 => std.Target.x86.featureSetHas(target.result.cpu.features, .pclmul),
        else => false,
    };
    if (!supported)
        @panic("Zev CRC comparison requires a little-endian AArch64 AES/PMULL or x86_64 PCLMUL target");

    const dep = b.dependency("zev", .{ .target = target, .optimize = optimize });
    const crc = b.createModule(.{
        .root_source_file = dep.path("bench/workloads/crc.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "zev", .module = dep.module("zev") }},
    });
    const signature = fn (u32, []const u8) u32;
    const group = zev.addKernels(b, dep, .{
        .name = "vort-format-crc",
        .source = b.path("zev_kernels.zig"),
        .target = target,
        .optimize = optimize,
        .mode = .direct,
        .observe_calls = observe,
        .imports = &.{.{ .name = "crc", .module = crc }},
    }, .{
        .ieee = .{ .signature = signature, .cases = .{} },
        .castagnoli = .{ .signature = signature, .cases = .{} },
    });
    vort.addImport("zev_format_crc", group);
    driver.addImport("zev_format_crc", group);
    b.step("audit", "Audit the final Vort format consumer").dependOn(&zev.auditKernels(b, exe, group).step);
}
