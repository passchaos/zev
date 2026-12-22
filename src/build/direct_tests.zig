const std = @import("std");
const kernels = @import("kernels.zig");

pub fn add(b: *std.Build, dep: *std.Build.Dependency, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const helper = @import("fixture_graph.zig").helper(b, dep, target, optimize);
    const text = kernels.addKernels(b, dep, .{
        .name = "c-direct-consumer",
        .source = b.path("tests/kernels/source.zig"),
        .target = target,
        .optimize = optimize,
        .mode = if (target.result.os.tag == .freebsd) .auto else .direct,
        .observe_calls = true,
        .imports = &.{.{ .name = "helper", .module = helper }},
    }, .{
        .countStarts = .{ .signature = fn ([]const u8) usize, .length_arg = 0, .cases = .{.{ .profile = .x86_v3 }} },
    });
    // Use the same retargeted Zev module as the kernel's import graph.
    const zev = text.import_table.get("impl").?.import_table.get("zev").?;
    const executable = b.addExecutable(.{
        .name = "zev-direct-consumer",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/kernels/direct_c_main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "text", .module = text },
                .{ .name = "zev", .module = zev },
            },
        }),
    });
    executable.link_function_sections = true;
    executable.link_gc_sections = true;
    b.step("direct-c-consumer-artifact", "Install the baseline direct consumer using the C runtime")
        .dependOn(&b.addInstallArtifact(executable, .{}).step);
    b.step("direct-c-consumer-audit", "Audit the baseline C-entry direct consumer")
        .dependOn(&kernels.auditKernels(b, executable, text).step);
}
