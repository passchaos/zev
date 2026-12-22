const std = @import("std");
const kernels = @import("kernels.zig");

pub fn add(b: *std.Build, optimize: std.builtin.OptimizeMode) void {
    const vector_target = b.resolveTargetQuery(.{ .cpu_arch = .riscv64, .os_tag = .linux, .abi = .musl, .cpu_model = .baseline, .cpu_features_add = std.Target.riscv.featureSet(&.{.v}) });
    const lib = b.createModule(.{ .root_source_file = b.path("src/root.zig"), .target = vector_target, .optimize = optimize });
    const object = b.addObject(.{ .name = "zev-rvv-intrinsics", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/rvv/kernels.zig"),
        .target = vector_target,
        .optimize = optimize,
        .imports = &.{.{ .name = "zev", .module = lib }},
    }), .use_llvm = true });
    const install = b.addInstallFile(object.getEmittedBin(), "lib/zev-rvv-intrinsics.o");
    b.step("rvv-intrinsics-artifact", "Install actual-VL RVV count and VLEN CSR scalar ABI object").dependOn(&install.step);
    const baseline = b.resolveTargetQuery(.{ .cpu_arch = .riscv64, .os_tag = .linux, .abi = .musl, .cpu_model = .baseline });
    const dep = b.allocator.create(std.Build.Dependency) catch @panic("OOM");
    dep.* = .{ .builder = b };
    const runtime = kernels.addKernels(b, dep, .{ .name = "rvv-guest-runtime", .source = b.path("tests/rvv/runtime_kernels.zig"), .target = baseline, .optimize = optimize, .scope = .thread, .observe_calls = true, .object_backend = .llvm }, .{
        .countStarts = .{ .signature = fn ([]const u8) usize, .length_arg = 0, .cases = .{.{ .profile = .riscv_v, .entry = "countStartsRvv" }} },
        .vectorBytes = .{ .signature = fn () usize, .cases = .{.{ .profile = .riscv_v, .entry = "vectorBytesRvv" }} },
    });
    const guest_lto = b.option(std.zig.LtoMode, "rvv-guest-lto", "Consumer LTO mode for the RVV guest") orelse .none;
    const guest = b.addExecutable(.{ .name = "zev-rvv-guest", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/rvv/guest.zig"),
        .target = baseline,
        .optimize = optimize,
        .strip = false,
        .link_libc = true,
        .imports = &.{ .{ .name = "dispatch", .module = runtime.import_table.get("dispatch").? }, .{ .name = "rvv_plan", .module = runtime }, .{ .name = "fork_checks", .module = b.createModule(.{ .root_source_file = b.path("tests/support/thread_fork.zig"), .target = baseline, .optimize = optimize }) } },
    }), .use_llvm = true });
    guest.lto = guest_lto;
    if (guest_lto != .none) guest.use_lld = true;
    b.step("rvv-guest-artifact", "Install full Linux guest RVV differential and permission-transition checks").dependOn(&b.addInstallArtifact(guest, .{}).step);
    b.step("rvv-guest-audit", "Audit generated RVV objects and the final Linux baseline boundary").dependOn(&kernels.auditKernels(b, guest, runtime).step);
    const strip_tool = b.option([]const u8, "rvv-guest-strip", "LLVM strip for the RISC-V Linux guest") orelse "llvm-strip";
    const strip = b.addSystemCommand(&.{ strip_tool, "--strip-all", "-o" });
    const stripped_name = b.fmt("zev-rvv-guest-{s}-stripped", .{@tagName(guest_lto)});
    const stripped = strip.addOutputFileArg(stripped_name);
    strip.addFileArg(guest.getEmittedBin());
    const stripped_step = b.step("rvv-guest-stripped-artifact", "Install and audit the stripped Linux RVV guest");
    stripped_step.dependOn(&b.addInstallFile(stripped, b.fmt("bin/{s}", .{stripped_name})).step);
    stripped_step.dependOn(&kernels.auditKernelGroupsWithOptions(b, guest, &.{runtime}, .{ .artifact = stripped }).step);
    if (guest_lto != .none) {
        const symbols = b.fmt("rvv-guest/symbols/{s}", .{@tagName(guest_lto)});
        stripped_step.dependOn(&b.addInstallFile(guest.getEmittedBin(), symbols).step);
    }
    const state = b.addExecutable(.{ .name = "zev-rvv-state", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/rvv/state.zig"),
        .target = baseline,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "rvv_state", .module = b.createModule(.{ .root_source_file = b.path("src/dispatch/rvv_state.zig"), .target = baseline, .optimize = optimize }) }},
    }) });
    b.step("rvv-state-artifact", "Install baseline RISC-V real HWCAP and current-thread OS state checks").dependOn(&b.addInstallArtifact(state, .{}).step);
    const state_run = b.addSystemCommand(&.{"python3"});
    state_run.addFileArg(b.path("tools/check_rvv_state_execution.py"));
    state_run.addArg("--artifact");
    state_run.addFileArg(state.getEmittedBin());
    state_run.addArg("--output");
    _ = state_run.addOutputFileArg("rvv_state_execution.json");
    b.step("test-rvv-state-execution", "Execute real RVV capability and OS state checks without executing RVV code").dependOn(&state_run.step);
    const features = struct {
        fn names(build: *std.Build, target: std.Target) []const []const u8 {
            var result: std.ArrayList([]const u8) = .empty;
            for (target.cpu.arch.allFeaturesList(), 0..) |feature, i| if (target.cpu.features.isEnabled(@intCast(i))) {
                if (feature.llvm_name) |name| result.append(build.allocator, name) catch @panic("OOM");
            };
            return result.items;
        }
    };
    const manifest = std.json.Stringify.valueAlloc(b.allocator, .{
        .arch = "riscv64",
        .optimize = @tagName(optimize),
        .backend = "stage2_llvm",
        .llvm_features = features.names(b, vector_target.result),
        .baseline_llvm_features = features.names(b, baseline.result),
        .symbols = .{ "zev_rvv_count_starts", "zev_rvv_vector_bytes" },
    }, .{}) catch @panic("OOM");
    const files = b.addWriteFiles();
    const audit = b.addSystemCommand(&.{"python3"});
    audit.addFileArg(b.path("tools/check_rvv_object.py"));
    for ([_][]const u8{ "disassembly.py", "elf_tables.py", "sections.py", "riscv.py", "__init__.py" }) |name| audit.addFileInput(b.path(b.fmt("tools/isa_audit/{s}", .{name})));
    audit.addArg("--object");
    audit.addFileArg(object.getEmittedBin());
    audit.addArg("--manifest");
    audit.addFileArg(files.add("rvv_manifest.json", manifest));
    audit.addArgs(&.{ "--zig", b.graph.zig_exe, "--objdump", b.option([]const u8, "rvv-objdump", "LLVM objdump with RISC-V support") orelse "llvm-objdump", "--output" });
    _ = audit.addOutputFileArg("rvv_object_audit.json");
    b.step("rvv-intrinsics-audit", "Audit all raw RVV object instructions and baseline permission rejection").dependOn(&audit.step);
    const negative = b.step("test-rvv-negative", "Reject RVV intrinsics without the architecture, V feature or LLVM backend");
    for (0..3) |case| {
        const target = b.resolveTargetQuery(.{ .cpu_arch = if (case == 0) .aarch64 else .riscv64, .os_tag = .linux, .abi = .musl, .cpu_model = .baseline, .cpu_features_add = if (case == 2) std.Target.riscv.featureSet(&.{.v}) else .empty });
        const invalid_lib = b.createModule(.{ .root_source_file = b.path("src/root.zig"), .target = target, .optimize = optimize });
        const invalid = b.addObject(.{ .name = b.fmt("rvv-negative-{d}", .{case}), .root_module = b.createModule(.{
            .root_source_file = b.path("tests/rvv/kernels.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "zev", .module = invalid_lib }},
        }), .use_llvm = case != 2 });
        invalid.expect_errors = .{ .contains = if (case == 2) "zev RVV intrinsics require the stock LLVM backend (-fllvm)" else "zev RVV intrinsics require a riscv64 object compiled with v" };
        negative.dependOn(&invalid.step);
    }
}
