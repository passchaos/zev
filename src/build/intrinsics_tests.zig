const std = @import("std");

pub fn add(b: *std.Build, zev_mod: *std.Build.Module, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    @import("interleaved_tests.zig").add(b, zev_mod, target, optimize);
    const extension = b.addTest(.{ .name = "zev-ops-extension-tests", .root_module = zev_mod, .filters = &.{"extended "} });
    b.step("test-ops-extension", "Verify extended portable integer, lookup and numeric semantics").dependOn(&b.addRunArtifact(extension).step);
    b.step("test-ops-extension-compile", "Compile extended portable operations without executing foreign code").dependOn(&extension.step);
    b.step("ops-extension-artifact", "Install extended portable operation tests for target inspection").dependOn(&b.addInstallArtifact(extension, .{}).step);
    const examples = b.createModule(.{
        .root_source_file = b.path("examples/intrinsics.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "zev", .module = zev_mod }},
    });
    const example_tests = b.addTest(.{ .name = "zev-intrinsics-examples-tests", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/intrinsics_examples.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "intrinsics_examples", .module = examples }},
    }) });
    b.step("test-intrinsics-examples", "Verify byte, pixel and PCM consumers of extended intrinsics").dependOn(&b.addRunArtifact(example_tests).step);
    b.step("test-intrinsics-examples-compile", "Compile extended intrinsics consumers without executing foreign code").dependOn(&example_tests.step);
    const intrinsics = b.addTest(.{ .name = "zev-polynomial-tests", .root_module = b.createModule(.{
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
    // Use the stock LLVM backend for packed x86 assembly, including Debug.
    // Portable operation tests keep the default compiler backend.
    if (target.result.cpu.arch == .x86_64) intrinsic_tests.use_llvm = true;
    const intrinsics_step = b.step("test-intrinsics", "Run ISA intrinsics on supported compiled targets");
    intrinsics_step.dependOn(&b.addRunArtifact(intrinsic_tests).step);
    intrinsics_step.dependOn(&b.top_level_steps.get("test-intrinsics-polynomial").?.step);
    const intrinsics_compile_step = b.step("test-intrinsics-compile", "Compile ISA intrinsic tests without executing target code");
    intrinsics_compile_step.dependOn(&intrinsic_tests.step);
    const intrinsic_artifact_step = b.step("intrinsics-artifact", "Install the ISA test executable for instruction inspection");
    intrinsic_artifact_step.dependOn(&b.addInstallArtifact(intrinsic_tests, .{}).step);

    const intrinsics_negative_step = b.step("test-intrinsics-negative", "Reject ISA intrinsics outside their compiled target features");
    const packed_errors = [_][]const u8{
        "zev shuffleBytes requires an x86_64 object compiled with ssse3",
        "zev packed integer instruction requires an x86_64 object compiled with sse2",
        "zev packed integer instruction requires an x86_64 object compiled with sse2",
        "zev packed integer instruction requires an x86_64 object compiled with sse2",
        "zev packed integer instruction requires an x86_64 object compiled with sse2",
        "zev tableLookup requires an aarch64 object compiled with neon",
        "gatherAvx2 requires an x86_64 target compiled with AVX2",
    };
    for (packed_errors, 0..) |message, operation| {
        const architecture: std.Target.Cpu.Arch = if (operation == 5) .aarch64 else .x86_64;
        const sub = if (architecture == .aarch64) std.Target.aarch64.featureSet(&.{.neon}) else if (operation != 0) std.Target.x86.featureSet(&.{.sse2}) else std.Target.Cpu.Feature.Set.empty;
        const baseline = b.resolveTargetQuery(.{ .cpu_arch = architecture, .os_tag = .linux, .abi = .musl, .cpu_model = .baseline, .cpu_features_sub = sub });
        const lib = b.createModule(.{ .root_source_file = b.path("src/root.zig"), .target = baseline, .optimize = optimize });
        const options = b.addOptions();
        options.addOption(usize, "operation", operation);
        const mod = b.createModule(.{
            .root_source_file = b.path("tests/negative_extended_intrinsics.zig"),
            .target = baseline,
            .optimize = optimize,
            .imports = &.{.{ .name = "zev", .module = lib }},
        });
        mod.addOptions("negative_options", options);
        const obj = b.addObject(.{ .name = b.fmt("extended-intrinsics-negative-{d}", .{operation}), .root_module = mod });
        obj.expect_errors = .{ .contains = message };
        intrinsics_negative_step.dependOn(&obj.step);
    }
    const self_hosted_target = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .musl, .cpu_model = .{ .explicit = &std.Target.x86.cpu.x86_64_v3 } });
    const self_hosted_lib = b.createModule(.{ .root_source_file = b.path("src/root.zig"), .target = self_hosted_target, .optimize = .Debug });
    for ([_]usize{ 0, 6 }) |operation| {
        const options = b.addOptions();
        options.addOption(usize, "operation", operation);
        const mod = b.createModule(.{
            .root_source_file = b.path("tests/negative_extended_intrinsics.zig"),
            .target = self_hosted_target,
            .optimize = .Debug,
            .imports = &.{.{ .name = "zev", .module = self_hosted_lib }},
        });
        mod.addOptions("negative_options", options);
        const obj = b.addObject(.{ .name = b.fmt("packed-self-hosted-negative-{d}", .{operation}), .root_module = mod });
        obj.use_llvm = false;
        obj.expect_errors = .{ .contains = if (operation == 0) "zev x86 packed intrinsics require Zig's LLVM backend (-fllvm)" else "gatherAvx2 requires Zig's LLVM backend (-fllvm)" };
        intrinsics_negative_step.dependOn(&obj.step);
    }
    const extension_negative = b.step("test-ops-extension-negative", "Reject invalid extended operation element categories");
    const extension_errors = [_][]const u8{
        "zev table lookup requires u8 elements",
        "zev integer operation requires integer elements",
        "zev integer operation requires integer elements",
        "zev floating operation requires floating elements",
        "zev intToFloat requires integer input and floating output",
        "zev intToFloat requires integer input and floating output",
        "zev floatToIntSat requires integer output",
        "compressStoreNeon requires 16 byte lanes and a little-endian AArch64 LLVM target with NEON",
        "gatherAvx2 requires 32-bit or 64-bit elements",
        "gatherAvx2 requires at least four 32-bit lanes",
    };
    for (extension_errors, 0..) |message, operation| {
        const options = b.addOptions();
        options.addOption(usize, "operation", operation);
        const mod = b.createModule(.{
            .root_source_file = b.path("tests/negative_extended_ops.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zev", .module = zev_mod }},
        });
        mod.addOptions("negative_options", options);
        const obj = b.addObject(.{ .name = b.fmt("extended-ops-negative-{d}", .{operation}), .root_module = mod });
        obj.expect_errors = .{ .contains = message };
        extension_negative.dependOn(&obj.step);
    }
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
