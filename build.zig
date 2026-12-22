const std = @import("std");
const package = @import("build.zig.zon");
pub const addKernels = @import("src/build/kernels.zig").addKernels;
pub const KernelOptions = @import("src/build/kernels.zig").Options;
pub const KernelObjectBackend = @import("src/build/backend.zig").Choice;
pub const auditKernels = @import("src/build/kernels.zig").auditKernels;
pub const auditKernelGroups = @import("src/build/kernels.zig").auditKernelGroups;
pub const auditKernelGroupsWithOptions = @import("src/build/kernels.zig").auditKernelGroupsWithOptions;
pub const AuditOptions = @import("src/build/kernels.zig").AuditOptions;

pub fn build(b: *std.Build) void {
    buildWithComparisonPreference(b, null);
}

/// Developer comparison manifests remain comptime data, including thresholds.
pub fn buildWithComparisonPreference(b: *std.Build, comptime preferred: ?usize) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const zev_mod = b.addModule("zev", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    @import("src/build/tests.zig").add(b, target, optimize);
    @import("src/build/proof_tests.zig").add(b);
    @import("src/build/comparison.zig").add(b, target, optimize, preferred);

    const exe = b.addExecutable(.{
        .name = "zev-demo",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zev", .module = zev_mod }},
        }),
    });
    b.installArtifact(exe);

    const run_step = b.step("run", "Run the zev demo");
    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    if (b.args) |args| run_cmd.addArgs(args);
    run_step.dependOn(&run_cmd.step);

    const lib_tests = b.addTest(.{ .name = "zev-core-tests", .root_module = zev_mod });
    const run_lib_tests = b.addRunArtifact(lib_tests);
    const core_step = b.step("test-core", "Test Block, masks, safe tails and portable algorithms");
    core_step.dependOn(&run_lib_tests.step);
    const core_compile_step = b.step("test-core-compile", "Compile core tests without running target code");
    core_compile_step.dependOn(&lib_tests.step);

    const memory_tests = b.addTest(.{
        .name = "zev-memory-tests",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/guard_pages.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{.{ .name = "zev", .module = zev_mod }},
        }),
    });
    const memory_step = b.step("test-memory", "Verify SIMD access against protected pages");
    memory_step.dependOn(&b.addRunArtifact(memory_tests).step);

    @import("src/build/intrinsics_tests.zig").add(b, zev_mod, target, optimize);

    const negative_step = b.step("test-core-negative", "Verify core compile-time rejection contracts");
    const expected_errors = [_][]const u8{
        "zev elements must be u8/i8/u16/i16/u32/i32/u64/i64/f32/f64",
        "zev cap must be positive",
        "zev fixed width must be a power of two from 1 through 64",
        "zev fixed width must be a power of two from 1 through 64",
        "zev repartition requires an integral element count",
        "expected type 'mask.Of(block.Block(u8,.{ .fixed = 4 }))', found 'mask.Of(block.Block(u16,.{ .fixed = 4 }))'",
        "integer sums require sumOrderedAs/sumTreeAs with explicit overflow semantics",
        "zev shuffle index is outside the vector",
        "zev mulAddPairs requires at least two i16 lanes",
    };
    for (expected_errors, 0..) |message, i| {
        const config = b.addOptions();
        config.addOption(usize, "case", i);
        const mod = b.createModule(.{
            .root_source_file = b.path("tests/negative_core.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zev", .module = zev_mod }},
        });
        mod.addOptions("negative_config", config);
        const obj = b.addObject(.{ .name = b.fmt("core-negative-{d}", .{i}), .root_module = mod });
        obj.expect_errors = .{ .contains = message };
        negative_step.dependOn(&obj.step);
    }

    const exe_tests = b.addTest(.{ .name = "zev-demo-tests", .root_module = exe.root_module });
    const run_exe_tests = b.addRunArtifact(exe_tests);

    const package_tests = b.addTest(.{
        .name = "zev-package-tests",
        .root_module = b.createModule(.{
            .root_source_file = b.path("package_test.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zev", .module = zev_mod }},
        }),
    });
    const run_package_tests = b.addRunArtifact(package_tests);
    const package_step = b.step("test-package", "Verify public package metadata and the consumer demo");
    package_step.dependOn(&run_package_tests.step);
    package_step.dependOn(&run_exe_tests.step);

    const signed_tag_tool_tests = b.addTest(.{
        .name = "zev-signed-tag-tests",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/check_signed_tag.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const run_signed_tag_tool_tests = b.addRunArtifact(signed_tag_tool_tests);

    const test_step = b.step("test", "Run all tests");
    test_step.dependOn(&run_lib_tests.step);
    test_step.dependOn(&run_exe_tests.step);
    test_step.dependOn(&run_package_tests.step);
    test_step.dependOn(&run_signed_tag_tool_tests.step);
    test_step.dependOn(negative_step);
    test_step.dependOn(memory_step);
    test_step.dependOn(&b.top_level_steps.get("test-intrinsics").?.step);
    test_step.dependOn(&b.top_level_steps.get("test-intrinsics-negative").?.step);
    test_step.dependOn(&b.top_level_steps.get("test-intrinsics-examples").?.step);
    test_step.dependOn(&b.top_level_steps.get("test-ops-extension-negative").?.step);
    test_step.dependOn(&b.top_level_steps.get("test-interleaved-examples").?.step);
    test_step.dependOn(&b.top_level_steps.get("test-interleaved-negative").?.step);

    const wasm = @import("src/build/wasm_tests.zig").add(b, optimize);
    const wasm_compile_step = wasm.compile;

    const aarch64_test_query: std.Target.Query = .{
        .cpu_arch = .aarch64,
        .os_tag = .linux,
        .abi = .musl,
    };
    const aarch64_test_mod = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = b.resolveTargetQuery(aarch64_test_query),
        .optimize = optimize,
    });
    const aarch64_tests = b.addTest(.{
        .name = "zev-aarch64-linux-musl-tests",
        .root_module = aarch64_test_mod,
    });
    const aarch64_compile_step = b.step("test-aarch64-compile", "Compile zev tests for aarch64-linux-musl");
    aarch64_compile_step.dependOn(&aarch64_tests.step);

    const aarch64_runner = b.option(
        []const u8,
        "aarch64-runner",
        "Command used by test-aarch64 to execute the aarch64-linux-musl test artifact, e.g. qemu-aarch64-static",
    ) orelse "qemu-aarch64-static";
    const run_aarch64_tests = b.addSystemCommand(&.{aarch64_runner});
    run_aarch64_tests.addArtifactArg(aarch64_tests);
    const aarch64_run_step = b.step("test-aarch64", "Run zev tests on aarch64-linux-musl via -Daarch64-runner");
    aarch64_run_step.dependOn(&run_aarch64_tests.step);

    const riscv64_test_query: std.Target.Query = .{
        .cpu_arch = .riscv64,
        .os_tag = .linux,
        .abi = .musl,
    };
    const riscv64_test_mod = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = b.resolveTargetQuery(riscv64_test_query),
        .optimize = optimize,
    });
    const riscv64_tests = b.addTest(.{
        .name = "zev-riscv64-linux-musl-tests",
        .root_module = riscv64_test_mod,
    });
    const riscv64_compile_step = b.step("test-riscv64-compile", "Compile zev tests for riscv64-linux-musl");
    riscv64_compile_step.dependOn(&riscv64_tests.step);

    const riscv64_runner = b.option(
        []const u8,
        "riscv64-runner",
        "Command used by test-riscv64 to execute the riscv64-linux-musl test artifact, e.g. qemu-riscv64-static",
    ) orelse "qemu-riscv64-static";
    const run_riscv64_tests = b.addSystemCommand(&.{riscv64_runner});
    run_riscv64_tests.addArtifactArg(riscv64_tests);
    const riscv64_run_step = b.step("test-riscv64", "Run zev tests on riscv64-linux-musl via -Driscv64-runner");
    riscv64_run_step.dependOn(&run_riscv64_tests.step);

    const qemu_run_step = b.step("test-qemu", "Run zev tests under QEMU user-mode for aarch64 and riscv64");
    qemu_run_step.dependOn(aarch64_run_step);
    qemu_run_step.dependOn(riscv64_run_step);

    const cross_test_compile_step = b.step("test-cross-compile", "Compile zev tests for non-host runnable targets");
    cross_test_compile_step.dependOn(wasm_compile_step);
    cross_test_compile_step.dependOn(aarch64_compile_step);
    cross_test_compile_step.dependOn(riscv64_compile_step);

    const check_cross_step = b.step("check-cross", "Compile zev for representative non-native SIMD targets");
    const cross_targets = [_]struct {
        name: []const u8,
        query: std.Target.Query,
    }{
        .{
            .name = "x86_64-linux-gnu",
            .query = .{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .gnu },
        },
        .{
            .name = "x86_64-linux-gnu-avx2",
            .query = .{
                .cpu_arch = .x86_64,
                .os_tag = .linux,
                .abi = .gnu,
                .cpu_features_add = std.Target.x86.featureSet(&.{.avx2}),
            },
        },
        .{
            .name = "x86_64-linux-gnu-avx2-fma-popcnt",
            .query = .{
                .cpu_arch = .x86_64,
                .os_tag = .linux,
                .abi = .gnu,
                .cpu_features_add = std.Target.x86.featureSet(&.{ .sse4_1, .sse4_2, .avx2, .fma, .popcnt }),
            },
        },
        .{
            .name = "x86_64-linux-gnu-avx512f",
            .query = .{
                .cpu_arch = .x86_64,
                .os_tag = .linux,
                .abi = .gnu,
                .cpu_features_add = std.Target.x86.featureSet(&.{.avx512f}),
            },
        },
        .{
            .name = "x86_64-linux-gnu-avx512-wide",
            .query = .{
                .cpu_arch = .x86_64,
                .os_tag = .linux,
                .abi = .gnu,
                .cpu_features_add = std.Target.x86.featureSet(&.{ .avx512f, .avx512bw, .avx512dq, .avx512vl, .avx512vpopcntdq }),
            },
        },
        .{
            .name = "aarch64-linux-gnu",
            .query = .{ .cpu_arch = .aarch64, .os_tag = .linux, .abi = .gnu },
        },
        .{
            .name = "aarch64-linux-gnu-neon",
            .query = .{
                .cpu_arch = .aarch64,
                .os_tag = .linux,
                .abi = .gnu,
                .cpu_features_add = std.Target.aarch64.featureSet(&.{.neon}),
            },
        },
        .{
            .name = "aarch64-linux-gnu-sve",
            .query = .{
                .cpu_arch = .aarch64,
                .os_tag = .linux,
                .abi = .gnu,
                .cpu_features_add = std.Target.aarch64.featureSet(&.{.sve}),
            },
        },
        .{
            .name = "aarch64-linux-gnu-sve2",
            .query = .{
                .cpu_arch = .aarch64,
                .os_tag = .linux,
                .abi = .gnu,
                .cpu_features_add = std.Target.aarch64.featureSet(&.{ .sve, .sve2 }),
            },
        },
        .{
            .name = "wasm32-wasi",
            .query = .{ .cpu_arch = .wasm32, .os_tag = .wasi, .abi = .musl },
        },
        .{
            .name = "wasm32-wasi-simd128",
            .query = .{
                .cpu_arch = .wasm32,
                .os_tag = .wasi,
                .abi = .musl,
                .cpu_features_add = std.Target.wasm.featureSet(&.{.simd128}),
            },
        },
        .{
            .name = "riscv64-linux-gnu",
            .query = .{ .cpu_arch = .riscv64, .os_tag = .linux, .abi = .gnu },
        },
        .{
            .name = "riscv64-linux-gnu-v",
            .query = .{
                .cpu_arch = .riscv64,
                .os_tag = .linux,
                .abi = .gnu,
                .cpu_features_add = std.Target.riscv.featureSet(&.{.v}),
            },
        },
        .{
            .name = "riscv64-linux-gnu-v-zvl256b",
            .query = .{
                .cpu_arch = .riscv64,
                .os_tag = .linux,
                .abi = .gnu,
                .cpu_features_add = std.Target.riscv.featureSet(&.{ .v, .zvl256b }),
            },
        },
    };
    for (cross_targets) |cross_target| {
        const cross_mod = b.createModule(.{
            .root_source_file = b.path("src/root.zig"),
            .target = b.resolveTargetQuery(cross_target.query),
            .optimize = optimize,
        });
        const cross_obj = b.addObject(.{
            .name = b.fmt("zev-{s}", .{cross_target.name}),
            .root_module = cross_mod,
        });
        check_cross_step.dependOn(&cross_obj.step);
    }

    const highway_path = b.option(
        []const u8,
        "highway-path",
        "Path to a Google Highway checkout whose root contains hwy/highway.h; omit to use the local compatibility shim",
    );
    const bench_min_ratio = b.option(
        []const u8,
        "bench-min-ratio",
        "Minimum acceptable Highway-time / zev-time ratio for prototype-bench-gate",
    ) orelse "0.90";
    const release_tag = b.option(
        []const u8,
        "release-tag",
        "Expected release tag for check-release-tag/release-gate, defaults to v<package version>",
    ) orelse b.fmt("v{s}", .{package.version});
    const signed_tag_mode = b.option(
        []const u8,
        "signed-tag-mode",
        "Mode for check-signed-tag: require enforces git tag -v, diagnose reports without failing",
    ) orelse "require";
    const bench_options = b.addOptions();
    bench_options.addOption([]const u8, "highway_backend", if (highway_path) |_| "google-highway" else "compat-shim");

    // Historical prototype benchmarks remain reproducible without exposing their API
    // through the new portable kernel package.
    const prototype_mod = b.createModule(.{
        .root_source_file = b.path("bench/prototype.zig"),
        .target = target,
        .optimize = optimize,
    });
    const bench_mod = b.createModule(.{
        .root_source_file = b.path("bench/compare.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "zev", .module = prototype_mod }},
    });
    bench_mod.addOptions("bench_options", bench_options);
    bench_mod.addIncludePath(if (highway_path) |path| .{ .cwd_relative = path } else b.path("tools/highway_compat"));
    bench_mod.addCSourceFile(.{
        .file = b.path("bench/highway_baseline.cpp"),
        .flags = &.{"-std=c++17"},
        .language = .cpp,
    });
    bench_mod.linkSystemLibrary("c++", .{});

    const bench_exe = b.addExecutable(.{
        .name = "zev-bench",
        .root_module = bench_mod,
    });
    const install_bench_step = b.step("install-prototype-bench", "Build and install the historical prototype benchmark");
    install_bench_step.dependOn(&b.addInstallArtifact(bench_exe, .{}).step);

    const bench_step = b.step("prototype-bench", "Run the historical prototype comparison benchmarks");
    const bench_cmd = b.addRunArtifact(bench_exe);
    if (b.args) |args| bench_cmd.addArgs(args);
    bench_step.dependOn(&bench_cmd.step);

    const bench_matrix_step = b.step("prototype-bench-matrix", "Run historical prototype benchmarks across input sizes");
    const bench_small = b.addRunArtifact(bench_exe);
    bench_small.addArgs(&.{ "1024", "100", "3" });
    const bench_medium = b.addRunArtifact(bench_exe);
    bench_medium.addArgs(&.{ "4096", "100", "3" });
    bench_medium.step.dependOn(&bench_small.step);
    const bench_large = b.addRunArtifact(bench_exe);
    bench_large.addArgs(&.{ "16384", "50", "3" });
    bench_large.step.dependOn(&bench_medium.step);
    bench_matrix_step.dependOn(&bench_large.step);

    const bench_gate_step = b.step("prototype-bench-gate", "Run the historical prototype performance gate");
    const gate_small = b.addRunArtifact(bench_exe);
    gate_small.addArgs(&.{ "1024", "2000", "11", bench_min_ratio });
    const gate_medium = b.addRunArtifact(bench_exe);
    gate_medium.addArgs(&.{ "4096", "1000", "9", bench_min_ratio });
    gate_medium.step.dependOn(&gate_small.step);
    const gate_large = b.addRunArtifact(bench_exe);
    gate_large.addArgs(&.{ "16384", "200", "7", bench_min_ratio });
    gate_large.step.dependOn(&gate_medium.step);
    bench_gate_step.dependOn(&gate_large.step);

    const release_options = b.addOptions();
    release_options.addOption([]const u8, "version", package.version);
    const tag_check_mod = b.createModule(.{
        .root_source_file = b.path("tools/check_release_tag.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "zev", .module = zev_mod }},
    });
    tag_check_mod.addOptions("release_options", release_options);
    const tag_check_exe = b.addExecutable(.{
        .name = "zev-check-release-tag",
        .root_module = tag_check_mod,
    });
    const tag_check_step = b.step("check-release-tag", "Validate release tag and package version consistency");
    const tag_check_cmd = b.addRunArtifact(tag_check_exe);
    tag_check_cmd.addArg(release_tag);
    tag_check_step.dependOn(&tag_check_cmd.step);

    const signed_tag_check_mod = b.createModule(.{
        .root_source_file = b.path("tools/check_signed_tag.zig"),
        .target = target,
        .optimize = optimize,
    });
    const signed_tag_check_exe = b.addExecutable(.{
        .name = "zev-check-signed-tag",
        .root_module = signed_tag_check_mod,
    });
    const signed_tag_check_step = b.step("check-signed-tag", "Verify release tag exists and passes git tag -v");
    const signed_tag_check_cmd = b.addRunArtifact(signed_tag_check_exe);
    signed_tag_check_cmd.addArg(release_tag);
    signed_tag_check_cmd.addArg(b.fmt("--mode={s}", .{signed_tag_mode}));
    signed_tag_check_step.dependOn(&signed_tag_check_cmd.step);

    const prototype_release_gate = b.step("prototype-release-gate", "Run the historical prototype comparison and package checks");
    prototype_release_gate.dependOn(test_step);
    prototype_release_gate.dependOn(check_cross_step);
    prototype_release_gate.dependOn(cross_test_compile_step);
    prototype_release_gate.dependOn(tag_check_step);
    prototype_release_gate.dependOn(bench_gate_step);

    const current_performance_gate = b.step("bench-gate", "Validate the frozen count, Vort CRC, and Hetu lexical policy decisions");
    const performance_check = b.addSystemCommand(&.{"python3"});
    performance_check.addFileArg(b.path("tools/check_performance_evidence.py"));
    for ([_][]const u8{ "tools/comparison/stats.py", "tools/comparison/__init__.py", "docs/evidence/count_calibration/summary.json", "docs/evidence/count_calibration/samples.tar.gz", "docs/evidence/count_corpus/training.bank", "docs/evidence/count_corpus/training.json", "docs/evidence/count_corpus/validation.bank", "docs/evidence/count_corpus/validation.json" }) |path|
        performance_check.addFileInput(b.path(path));
    current_performance_gate.dependOn(&performance_check.step);
    const crc_evidence = b.addSystemCommand(&.{"python3"});
    crc_evidence.addFileArg(b.path("tools/check_vort_crc_calibration.py"));
    for ([_][]const u8{ "tools/comparison/crc_trace.py", "tools/comparison/stats.py", "tools/comparison/__init__.py", "tools/freeze_vort_crc.py", "docs/evidence/vort_crc_calibration/environment.json", "docs/evidence/vort_crc_calibration/summary.json", "docs/evidence/vort_crc_calibration/samples.tar.gz" }) |path|
        crc_evidence.addFileInput(b.path(path));
    inline for (.{ "training", "validation" }) |split| {
        inline for (.{ "ieee", "castagnoli" }) |kind| {
            crc_evidence.addFileInput(b.path("docs/evidence/vort_crc_corpus/" ++ split ++ "-" ++ kind ++ ".bin.gz"));
            crc_evidence.addFileInput(b.path("docs/evidence/vort_crc_corpus/" ++ split ++ "-" ++ kind ++ ".json"));
        }
    }
    b.step("test-vort-crc-evidence", "Verify the frozen Vort CRC corpus and measured policy decisions").dependOn(&crc_evidence.step);
    current_performance_gate.dependOn(&crc_evidence.step);
    const lexical_evidence = b.addSystemCommand(&.{"python3"});
    lexical_evidence.addFileArg(b.path("tools/check_hetu_lexical_calibration.py"));
    for ([_][]const u8{ "tools/comparison/lexical_replay.py", "tools/comparison/stats.py", "tools/comparison/__init__.py", "tools/freeze_hetu_lexical.py", "docs/evidence/hetu_lexical_calibration/environment.json", "docs/evidence/hetu_lexical_calibration/summary.json", "docs/evidence/hetu_lexical_calibration/samples.tar.gz" }) |path|
        lexical_evidence.addFileInput(b.path(path));
    inline for (.{ "training", "validation" }) |split| {
        lexical_evidence.addFileInput(b.path("docs/evidence/hetu_lexical_corpus/" ++ split ++ ".bin.gz"));
        lexical_evidence.addFileInput(b.path("docs/evidence/hetu_lexical_corpus/" ++ split ++ ".json"));
    }
    b.step("test-hetu-lexical-evidence", "Verify the frozen Hetu model rows and measured lexical policy").dependOn(&lexical_evidence.step);
    current_performance_gate.dependOn(&lexical_evidence.step);
    const release_gate_step = b.step("release-gate", "Validate current kernels, packages, Wasm execution and archived count-policy decisions");
    release_gate_step.dependOn(test_step);
    release_gate_step.dependOn(check_cross_step);
    release_gate_step.dependOn(cross_test_compile_step);
    release_gate_step.dependOn(tag_check_step);
    release_gate_step.dependOn(current_performance_gate);
    release_gate_step.dependOn(wasm.run);
    release_gate_step.dependOn(&b.top_level_steps.get("test-interleaved-evidence").?.step);
    if (target.result.cpu.arch == .aarch64 and (target.result.os.tag == .linux or target.result.os.tag == .macos)) {
        release_gate_step.dependOn(&b.top_level_steps.get("test-interleaved-codegen").?.step);
        release_gate_step.dependOn(&b.top_level_steps.get("test-interleaved-codegen-run").?.step);
    }
    release_gate_step.dependOn(&b.top_level_steps.get("test-proof").?.step);
    release_gate_step.dependOn(&b.top_level_steps.get("test-proof-cross").?.step);
    for ([_][]const u8{ "test-kernels", "test-scalar-abi", "test-dispatch", "test-kernels-negative", "test-kernels-import-graph-negative", "test-kernels-package", "test-kernels-archive", "test-kernels-static", "test-kernels-static-negative", "test-workloads", "test-workloads-memory" }) |name|
        release_gate_step.dependOn(&b.top_level_steps.get(name).?.step);
    for ([_][]const u8{ "test-thread-plan", "test-thread-plan-negative", "test-thread-fork", "test-thread-migration" }) |name| {
        if (b.top_level_steps.get(name)) |entry| release_gate_step.dependOn(&entry.step);
    }
    if ((target.result.cpu.arch == .x86_64 or target.result.cpu.arch == .aarch64) and (target.result.os.tag == .linux or target.result.os.tag == .macos)) {
        for ([_][]const u8{ "test-kernels-audit", "test-kernels-static-audit", "test-workloads-audit", "test-thread-plan-audit", "test-thread-migration-audit" }) |name|
            release_gate_step.dependOn(&b.top_level_steps.get(name).?.step);
        if ((target.result.cpu.arch == .x86_64 and target.result.os.tag == .linux) or target.result.cpu.arch == .aarch64) {
            release_gate_step.dependOn(&b.top_level_steps.get("test-hotpath").?.step);
            release_gate_step.dependOn(&b.top_level_steps.get("test-hotpath-audit").?.step);
        }
    }

    const publish_gate_step = b.step("publish-gate", "Run release gate and require a cryptographically signed release tag");
    publish_gate_step.dependOn(release_gate_step);
    const publish_signed_tag_check_cmd = b.addRunArtifact(signed_tag_check_exe);
    publish_signed_tag_check_cmd.addArg(release_tag);
    publish_signed_tag_check_cmd.addArg("--mode=require");
    publish_gate_step.dependOn(&publish_signed_tag_check_cmd.step);
}
