const std = @import("std");
const kernels = @import("kernels.zig");

pub fn add(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const dep = b.allocator.create(std.Build.Dependency) catch @panic("OOM");
    dep.* = .{ .builder = b };
    var query = target.query;
    query.cpu_model = .baseline;
    query.cpu_features_add = .empty;
    query.cpu_features_sub = .empty;
    const baseline = b.resolveTargetQuery(query);
    const module = kernels.addKernels(b, dep, .{ .name = "workloads", .source = b.path("bench/workloads/kernels.zig"), .target = baseline, .optimize = optimize, .observe_calls = true }, .{
        .countStarts = .{ .signature = fn ([]const u8) usize, .length_arg = 0, .cases = .{
            .{ .profile = .x86_v3 }, .{ .profile = .arm_neon, .entry = "countOptimized" },
        } },
        .ieee = .{ .signature = fn (u32, []const u8) u32, .length_arg = 1, .cases = .{
            .{ .profile = .x86_vpclmul, .entry = "ieeePclmul", .requires_len = 128 },
            .{ .profile = .x86_pclmul, .entry = "ieeePclmul", .requires_len = 128 },
            .{ .profile = .arm_pmull, .entry = "ieeePmull", .requires_len = 128 },
        } },
        .castagnoli = .{ .signature = fn (u32, []const u8) u32, .length_arg = 1, .cases = .{
            .{ .profile = .x86_vpclmul, .entry = "castagnoliPclmul", .requires_len = 128 },
            .{ .profile = .x86_pclmul, .entry = "castagnoliPclmul", .requires_len = 128 },
            .{ .profile = .x86_sse42, .entry = "castagnoliSse42" },
            .{ .profile = .arm_pmull, .entry = "castagnoliPmull", .requires_len = 128 },
            .{ .profile = .arm_crc32, .entry = "castagnoliArm" },
        } },
        .lexicalMeans = .{ .signature = fn ([]const u16, []const u32, usize, []f32) usize, .cases = .{
            .{ .profile = .x86_v3 }, .{ .profile = .arm_i8mm },
        } },
        .lexical8 = .{ .signature = fn ([]const u16, []const u32, usize, []f32) usize, .cases = .{} },
    });
    const shared = kernels.addKernels(b, dep, .{ .name = "shared-workload", .source = b.path("bench/workloads/kernels.zig"), .target = baseline, .optimize = optimize }, .{
        .countStarts = .{ .signature = fn ([]const u8) usize, .cases = .{
            .{ .profile = .x86_v3 }, .{ .profile = .arm_i8mm },
        } },
    });
    const tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/workloads.zig"),
        .target = baseline,
        .optimize = optimize,
        .imports = &.{ .{ .name = "workloads", .module = module }, .{ .name = "shared", .module = shared } },
    }) });
    const workload_step = b.step("test-workloads", "Verify real text, incremental CRC and ordered BF16 lexical workloads");
    workload_step.dependOn(&b.addRunArtifact(tests).step);
    const compile_step = b.step("test-workloads-compile", "Compile real workloads without executing target code");
    compile_step.dependOn(&tests.step);
    // Keep the ordered tile's exhaustive numeric/guard tests in the normal
    // workload gate, with a focused step for inexpensive kernel iteration.
    const lexical_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/lexical_ordered.zig"),
        .target = baseline,
        .optimize = optimize,
        .link_libc = baseline.result.os.tag == .linux or baseline.result.os.tag == .macos,
        .imports = &.{
            .{ .name = "lexical", .module = b.createModule(.{
                .root_source_file = b.path("bench/workloads/lexical.zig"),
                .target = baseline,
                .optimize = optimize,
                .imports = &.{.{ .name = "zev", .module = b.createModule(.{
                    .root_source_file = b.path("src/root.zig"),
                    .target = baseline,
                    .optimize = optimize,
                }) }},
            }) },
        },
    }) });
    const tiles_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/lexical_tiles.zig"),
        .target = baseline,
        .optimize = optimize,
        .link_libc = baseline.result.os.tag == .linux or baseline.result.os.tag == .macos,
        .imports = &.{
            .{ .name = "tiles", .module = b.createModule(.{
                .root_source_file = b.path("bench/workloads/lexical_tiles.zig"),
                .target = baseline,
                .optimize = optimize,
                .imports = &.{.{ .name = "zev", .module = b.createModule(.{
                    .root_source_file = b.path("src/root.zig"),
                    .target = baseline,
                    .optimize = optimize,
                }) }},
            }) },
        },
    }) });
    const wide_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/lexical_wide.zig"),
        .target = baseline,
        .optimize = optimize,
        .link_libc = baseline.result.os.tag == .linux or baseline.result.os.tag == .macos,
        .imports = &.{
            .{ .name = "wide", .module = b.createModule(.{
                .root_source_file = b.path("bench/workloads/lexical_wide.zig"),
                .target = baseline,
                .optimize = optimize,
                .imports = &.{.{ .name = "zev", .module = b.createModule(.{
                    .root_source_file = b.path("src/root.zig"),
                    .target = baseline,
                    .optimize = optimize,
                }) }},
            }) },
        },
    }) });
    const lexical_run = b.addRunArtifact(lexical_tests);
    const tiles_run = b.addRunArtifact(tiles_tests);
    const wide_run = b.addRunArtifact(wide_tests);
    const lexical_step = b.step("test-lexical", "Verify ordered BF16 tiles, all bit patterns and protected-page tails");
    lexical_step.dependOn(&lexical_run.step);
    lexical_step.dependOn(&tiles_run.step);
    lexical_step.dependOn(&wide_run.step);
    workload_step.dependOn(&lexical_run.step);
    workload_step.dependOn(&tiles_run.step);
    workload_step.dependOn(&wide_run.step);
    compile_step.dependOn(&lexical_tests.step);
    compile_step.dependOn(&tiles_tests.step);
    compile_step.dependOn(&wide_tests.step);
    const memory = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/workload_guard_pages.zig"),
        .target = baseline,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "workloads", .module = module }},
    }) });
    b.step("test-workloads-memory", "Verify real workload kernels against inaccessible neighboring pages").dependOn(&b.addRunArtifact(memory).step);
    const exe = b.addExecutable(.{ .name = "zev-workload-audit", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/workload_audit.zig"),
        .target = baseline,
        .optimize = optimize,
        .imports = &.{.{ .name = "workloads", .module = module }},
    }) });
    b.step("test-workloads-audit", "Audit real workload objects and the final executable").dependOn(&kernels.auditKernels(b, exe, module).step);
    b.step("test-workloads-paths", "Run the audited executable and report actual workload entry hits").dependOn(&b.addRunArtifact(exe).step);
}
