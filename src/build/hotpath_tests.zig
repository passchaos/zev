const std = @import("std");
const kernels = @import("kernels.zig");
const backend = @import("backend.zig");

pub fn add(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const dep = b.allocator.create(std.Build.Dependency) catch @panic("OOM");
    dep.* = .{ .builder = b };
    var query = target.query;
    query.cpu_model = .baseline;
    query.cpu_features_add = .empty;
    query.cpu_features_sub = .empty;
    const baseline = b.resolveTargetQuery(query);
    const supported = (baseline.result.cpu.arch == .x86_64 and baseline.result.os.tag == .linux) or
        (baseline.result.cpu.arch == .aarch64 and (baseline.result.os.tag == .linux or baseline.result.os.tag == .macos));
    const run = b.step("test-hotpath", "Execute release Plan calls without entry counters");
    const artifact = b.step("hotpath-artifact", "Install direct, pointer and length-route hot-path fixtures");
    const audit = b.step("test-hotpath-audit", "Verify final release dispatcher control flow and Plan pointer loads");
    if (!supported) {
        const unsupported = b.addFail("zev hot-path verification requires Linux x86-64 or Linux/macOS AArch64");
        run.dependOn(&unsupported.step);
        artifact.dependOn(&unsupported.step);
        audit.dependOn(&unsupported.step);
        return;
    }
    const choice = b.option(backend.Choice, "hotpath-consumer-backend", "Backend for the release hot-path consumer") orelse .llvm;
    const python = b.option([]const u8, "hotpath-python", "Python with ISA decoders for hot-path audit") orelse "python3";
    const options: kernels.Options = .{ .name = "hot-plain", .source = b.path("tests/hotpath/kernels.zig"), .target = baseline, .optimize = optimize, .mode = .direct };
    const plain = kernels.addKernels(b, dep, options, .{ .valueTag = fn (u64) u64 });
    var runtime_options = options;
    runtime_options.name = "hot-pointer";
    runtime_options.mode = .runtime;
    runtime_options.object_backend = .llvm;
    const pointer = kernels.addKernels(b, dep, runtime_options, .{ .valueTag = .{ .signature = fn (u64) u64, .cases = .{ .{ .profile = .x86_v3 }, .{ .profile = .arm_i8mm } } } });
    runtime_options.name = "hot-length";
    const length = kernels.addKernels(b, dep, runtime_options, .{ .lengthTag = .{ .signature = fn ([]const u8) usize, .length_arg = 0, .cases = .{
        .{ .profile = .x86_v4, .requires_len = 128, .prefer_from = 4096 },
        .{ .profile = .x86_v3, .requires_len = 32, .prefer_from = 64 },
        .{ .profile = .x86_v2, .requires_len = 8, .prefer_from = 16 },
        .{ .profile = .arm_i8mm, .requires_len = 128, .prefer_from = 512 },
        .{ .profile = .arm_dotprod, .requires_len = 32, .prefer_from = 64 },
    } } });
    const exe = b.addExecutable(.{ .name = "zev-hotpath", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/hotpath/consumer.zig"),
        .target = baseline,
        .optimize = optimize,
        .imports = &.{ .{ .name = "plain", .module = plain }, .{ .name = "pointer", .module = pointer }, .{ .name = "length", .module = length } },
    }) });
    backend.apply(exe, choice);
    exe.lto = .none;
    run.dependOn(&b.addRunArtifact(exe).step);
    artifact.dependOn(&b.addInstallArtifact(exe, .{}).step);
    const inspect = b.addSystemCommand(&.{python});
    inspect.addFileArg(b.path("tools/check_hotpath.py"));
    for ([_][]const u8{ "hotpath/__init__.py", "hotpath/flow.py", "hotpath/arm.py", "hotpath/x86.py", "isa_audit/disassembly.py", "isa_audit/sections.py", "isa_audit/elf_tables.py", "isa_audit/x86.py" }) |name|
        inspect.addFileInput(b.path(b.fmt("tools/{s}", .{name})));
    inspect.addArgs(&.{ "--arch", @tagName(baseline.result.cpu.arch), "--artifact" });
    inspect.addFileArg(exe.getEmittedBin());
    inspect.addArg("--output");
    _ = inspect.addOutputFileArg("hotpath.json");
    audit.dependOn(&inspect.step);
    audit.dependOn(&kernels.auditKernelGroups(b, exe, &.{ plain, pointer, length }).step);
}
