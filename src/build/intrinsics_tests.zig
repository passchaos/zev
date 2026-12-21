const std = @import("std");

pub fn add(b: *std.Build, zev_mod: *std.Build.Module, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const intrinsics = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/intrinsics/tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "zev", .module = zev_mod }},
    }) });
    b.step("test-intrinsics-polynomial", "Verify native polynomial multiplication and CRC instructions").dependOn(&b.addRunArtifact(intrinsics).step);
    b.step("test-intrinsics-polynomial-compile", "Compile polynomial intrinsics without executing foreign code").dependOn(&intrinsics.step);
    const intrinsic_tests = b.addTest(.{
        .name = "zev-intrinsics-tests",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/intrinsics.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zev", .module = zev_mod }},
        }),
    });
    const intrinsics_step = b.step("test-intrinsics", "Run ISA intrinsics on supported compiled targets");
    intrinsics_step.dependOn(&b.addRunArtifact(intrinsic_tests).step);
    intrinsics_step.dependOn(&b.top_level_steps.get("test-intrinsics-polynomial").?.step);
    const intrinsics_compile_step = b.step("test-intrinsics-compile", "Compile ISA intrinsic tests without executing target code");
    intrinsics_compile_step.dependOn(&intrinsic_tests.step);
    const intrinsic_artifact_step = b.step("intrinsics-artifact", "Install the ISA test executable for instruction inspection");
    intrinsic_artifact_step.dependOn(&b.addInstallArtifact(intrinsic_tests, .{}).step);

    const intrinsics_negative_step = b.step("test-intrinsics-negative", "Reject ISA intrinsics outside their compiled target features");
    const intrinsic_negatives = [_]struct { arch: std.Target.Cpu.Arch, message: []const u8 }{
        .{ .arch = .x86_64, .message = "zev carrylessMul requires an x86_64 object compiled with pclmul" },
        .{ .arch = .aarch64, .message = "zev dot product requires an aarch64 object compiled with dotprod" },
    };
    for (intrinsic_negatives) |negative| {
        const baseline = b.resolveTargetQuery(.{ .cpu_arch = negative.arch, .os_tag = .linux, .abi = .musl, .cpu_model = .baseline });
        const lib = b.createModule(.{ .root_source_file = b.path("src/root.zig"), .target = baseline, .optimize = optimize });
        const mod = b.createModule(.{
            .root_source_file = b.path("tests/negative_intrinsics.zig"),
            .target = baseline,
            .optimize = optimize,
            .imports = &.{.{ .name = "zev", .module = lib }},
        });
        const obj = b.addObject(.{ .name = b.fmt("intrinsics-negative-{s}", .{@tagName(negative.arch)}), .root_module = mod });
        obj.expect_errors = .{ .contains = negative.message };
        intrinsics_negative_step.dependOn(&obj.step);
    }
    for ([_]bool{ true, false }) |pmull| {
        const baseline = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .linux, .abi = .musl, .cpu_model = .baseline });
        const lib = b.createModule(.{ .root_source_file = b.path("src/root.zig"), .target = baseline, .optimize = optimize });
        const options = b.addOptions();
        options.addOption(bool, "pmull", pmull);
        const mod = b.createModule(.{
            .root_source_file = b.path("tests/negative_arm_polynomial.zig"),
            .target = baseline,
            .optimize = optimize,
            .imports = &.{.{ .name = "zev", .module = lib }},
        });
        mod.addOptions("negative_options", options);
        const obj = b.addObject(.{ .name = if (pmull) "pmull-negative" else "crc32c-word-negative", .root_module = mod });
        obj.expect_errors = .{ .contains = if (pmull) "zev carrylessMul requires an aarch64 object compiled with aes (PMULL)" else "zev crc32CWord requires an aarch64 object compiled with crc" };
        intrinsics_negative_step.dependOn(&obj.step);
    }
    const no_neon = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .linux, .abi = .musl, .cpu_model = .baseline, .cpu_features_sub = std.Target.aarch64.featureSet(&.{.neon}) });
    const sum_lib = b.createModule(.{ .root_source_file = b.path("src/root.zig"), .target = no_neon, .optimize = optimize });
    const sum_negative = b.addObject(.{ .name = "neon-sum-negative", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/negative_neon_sum.zig"),
        .target = no_neon,
        .optimize = optimize,
        .imports = &.{.{ .name = "zev", .module = sum_lib }},
    }) });
    sum_negative.expect_errors = .{ .contains = "zev byte sum requires an aarch64 object compiled with neon" };
    intrinsics_negative_step.dependOn(&sum_negative.step);
    for ([_]std.Target.Cpu.Arch{ .x86_64, .aarch64 }) |architecture| for ([_]bool{ false, true }) |byte| {
        const features = if (architecture == .x86_64) std.Target.x86.featureSet(&.{.pclmul}) else std.Target.aarch64.featureSet(&.{.aes});
        const baseline = b.resolveTargetQuery(.{ .cpu_arch = architecture, .os_tag = .linux, .abi = .musl, .cpu_model = .baseline, .cpu_features_add = features });
        const lib = b.createModule(.{ .root_source_file = b.path("src/root.zig"), .target = baseline, .optimize = optimize });
        const options = b.addOptions();
        options.addOption(bool, "byte", byte);
        const mod = b.createModule(.{
            .root_source_file = b.path("tests/negative_crc_instructions.zig"),
            .target = baseline,
            .optimize = optimize,
            .imports = &.{.{ .name = "zev", .module = lib }},
        });
        mod.addOptions("negative_options", options);
        const obj = b.addObject(.{ .name = b.fmt("crc-negative-{s}-{s}", .{ @tagName(architecture), if (byte) "byte" else "word" }), .root_module = mod });
        const method = if (byte) "crc32CByte" else "crc32CWord";
        obj.expect_errors = .{ .contains = b.fmt("zev {s} requires an {s} object compiled with {s}", .{ method, @tagName(architecture), if (architecture == .x86_64) "sse4_2" else "crc" }) };
        intrinsics_negative_step.dependOn(&obj.step);
    };
}
