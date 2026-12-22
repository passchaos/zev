const std = @import("std");

pub fn add(b: *std.Build, zev_mod: *std.Build.Module, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    @import("interleaved_benchmark.zig").add(b, target, optimize);
    const layout = b.addTest(.{ .name = "zev-interleaved-tests", .root_module = zev_mod, .filters = &.{"layout interleaved"} });
    b.step("test-interleaved", "Verify packed frame/channel memory, exact tails and protected pages").dependOn(&b.addRunArtifact(layout).step);
    b.step("test-interleaved-compile", "Compile packed frame/channel memory without executing foreign code").dependOn(&layout.step);
    const examples = b.createModule(.{ .root_source_file = b.path("examples/interleaved.zig"), .target = target, .optimize = optimize, .imports = &.{.{ .name = "zev", .module = zev_mod }} });
    const consumers = b.addTest(.{ .name = "zev-interleaved-consumers", .root_module = b.createModule(.{ .root_source_file = b.path("tests/interleaved_examples.zig"), .target = target, .optimize = optimize, .imports = &.{.{ .name = "interleaved_examples", .module = examples }} }) });
    b.step("test-interleaved-examples", "Verify RGB, RGBA and stereo consumers of exact vector memory").dependOn(&b.addRunArtifact(consumers).step);
    b.step("test-interleaved-examples-compile", "Compile layout consumers without target execution").dependOn(&consumers.step);
    const evidence = b.addSystemCommand(&.{"python3"});
    evidence.addFileArg(b.path("tools/check_interleaved_evidence.py"));
    for ([_][]const u8{ "tools/comparison/stats.py", "tools/comparison/__init__.py", "docs/evidence/interleaved/archive.json", "docs/evidence/interleaved/measurements.tar.gz", "docs/evidence/interleaved/summary.json", "docs/evidence/interleaved/consumer_instructions.json" }) |path| evidence.addFileInput(b.path(path));
    b.step("test-interleaved-evidence", "Recompute archived paired RGBA measurements and candidate checksums").dependOn(&evidence.step);

    const negative = b.step("test-interleaved-negative", "Reject unsupported interleaved channels and NEON targets or elements");
    const cases = [_]struct { operation: usize, arch: std.Target.Cpu.Arch = .aarch64, no_neon: bool = false, message: []const u8 }{
        .{ .operation = 0, .arch = .x86_64, .message = "zev NEON interleaved memory requires an aarch64 object with neon" },
        .{ .operation = 0, .no_neon = true, .message = "zev NEON interleaved memory requires an aarch64 object with neon" },
        .{ .operation = 1, .no_neon = true, .message = "zev NEON interleaved memory requires an aarch64 object with neon" },
        .{ .operation = 2, .message = "zev NEON interleaved memory requires 2, 3 or 4 channels" },
        .{ .operation = 3, .message = "zev NEON 64-bit structure memory requires elements up to 32 bits" },
        .{ .operation = 4, .message = "zev interleaved memory requires 2, 3, 4 or 8 channels" },
    };
    for (cases, 0..) |case, index| {
        const invalid_target = b.resolveTargetQuery(.{ .cpu_arch = case.arch, .os_tag = .linux, .abi = .musl, .cpu_model = .baseline, .cpu_features_sub = if (case.no_neon) std.Target.aarch64.featureSet(&.{.neon}) else .empty });
        const lib = b.createModule(.{ .root_source_file = b.path("src/root.zig"), .target = invalid_target, .optimize = optimize });
        const options = b.addOptions();
        options.addOption(usize, "operation", case.operation);
        const mod = b.createModule(.{ .root_source_file = b.path("tests/negative_interleaved.zig"), .target = invalid_target, .optimize = optimize, .imports = &.{.{ .name = "zev", .module = lib }} });
        mod.addOptions("negative_options", options);
        const object = b.addObject(.{ .name = b.fmt("interleaved-negative-{d}", .{index}), .root_module = mod });
        object.expect_errors = .{ .contains = case.message };
        negative.dependOn(&object.step);
    }

    const executable = b.addExecutable(.{ .name = "zev-interleaved-codegen", .root_module = b.createModule(.{ .root_source_file = b.path("tests/interleaved_codegen.zig"), .target = target, .optimize = optimize, .imports = &.{.{ .name = "zev", .module = zev_mod }} }), .use_llvm = true });
    executable.rdynamic = true;
    var symbols: std.ArrayList([]const u8) = .empty;
    for ([_]usize{ 8, 16, 32, 64 }) |bits| for ([_]usize{ 8, 16 }) |bytes| {
        if (bytes == 8 and bits == 64) continue;
        for ([_]usize{ 2, 3, 4 }) |channels| symbols.append(b.allocator, b.fmt("zev_layout_u{d}_{d}_{d}", .{ bits, bytes, channels })) catch @panic("OOM");
    };
    executable.root_module.export_symbol_names = symbols.items;
    executable.lto = .none;
    b.step("interleaved-codegen-artifact", "Install final scalar-ABI interleaved instruction fixtures").dependOn(&b.addInstallArtifact(executable, .{}).step);
    b.step("test-interleaved-codegen-run", "Execute every exported interleaved instruction fixture").dependOn(&b.addRunArtifact(executable).step);
    const audit_step = b.step("test-interleaved-codegen", "Verify final AArch64 LD2/3/4 and ST2/3/4 arrangements");
    const objdump = b.option([]const u8, "interleaved-objdump", "LLVM objdump for final layout instructions") orelse "llvm-objdump";
    if (target.result.cpu.arch == .aarch64 and (target.result.os.tag == .linux or target.result.os.tag == .macos)) {
        const audit = b.addSystemCommand(&.{"python3"});
        audit.addFileArg(b.path("tools/check_interleaved_codegen.py"));
        for ([_][]const u8{ "__init__.py", "arm.py", "disassembly.py", "sections.py", "elf_tables.py" }) |name| audit.addFileInput(b.path(b.fmt("tools/isa_audit/{s}", .{name})));
        audit.addArg("--artifact");
        audit.addFileArg(executable.getEmittedBin());
        audit.addArgs(&.{ "--objdump", objdump, "--os", @tagName(target.result.os.tag), "--output" });
        const report = audit.addOutputFileArg("interleaved_codegen.json");
        audit_step.dependOn(&audit.step);
        b.step("interleaved-codegen-report", "Install final AArch64 layout instruction report").dependOn(&b.addInstallFile(report, "interleaved_codegen.json").step);
    } else {
        audit_step.dependOn(&b.addFail("interleaved structure instruction audit requires an AArch64 Linux/macOS target").step);
    }
}
