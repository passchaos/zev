const std = @import("std");

pub const Steps = struct {
    core: *std.Build.Step,
    memory: *std.Build.Step,
};

pub fn add(b: *std.Build, zev_mod: *std.Build.Module, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) Steps {
    const core = b.addTest(.{ .name = "zev-core-tests", .root_module = zev_mod });
    const core_step = b.step("test-core", "Test Block, masks, safe tails and portable algorithms");
    core_step.dependOn(&b.addRunArtifact(core).step);
    b.step("test-core-compile", "Compile core tests without running target code").dependOn(&core.step);

    const memory_mod = b.createModule(.{
        .root_source_file = b.path("tests/guard_pages.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "zev", .module = zev_mod }},
    });
    const memory = b.addTest(.{ .name = "zev-memory-tests", .root_module = memory_mod });
    const memory_step = b.step("test-memory", "Verify SIMD access against protected pages");
    memory_step.dependOn(&b.addRunArtifact(memory).step);

    // Reduction guards have an independent root so leaf-size iteration does
    // not rebuild or run the unrelated SIMD/bitmap protected-page suites.
    const reduce_memory = b.addTest(.{
        .name = "zev-reduce-memory-tests",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/reduce_guard_pages.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{.{ .name = "zev", .module = zev_mod }},
        }),
    });
    const reduce_memory_run = b.addRunArtifact(reduce_memory);
    b.step("test-reduce-memory", "Verify tree sums against protected pages").dependOn(&reduce_memory_run.step);
    memory_step.dependOn(&reduce_memory_run.step);

    const wrapping_widen = b.addTest(.{
        .name = "zev-wrapping-widen-tests",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/wrapping_widen.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = target.result.os.tag == .linux,
            .imports = &.{.{ .name = "zev", .module = zev_mod }},
        }),
    });
    const wrapping_widen_run = b.addRunArtifact(wrapping_widen);
    b.step("test-wrapping-widen", "Verify widened modular sums, lane overflow and exact reads").dependOn(&wrapping_widen_run.step);
    b.step("test-wrapping-widen-compile", "Compile widened modular sum tests without execution").dependOn(&wrapping_widen.step);
    memory_step.dependOn(&wrapping_widen_run.step);

    // Keep focused iteration on the same roots and modules as the full gates:
    // changes to the public imports or guard-page fixture cannot be bypassed.
    const bitmap = b.addTest(.{
        .name = "zev-bitmap-tests",
        .root_module = zev_mod,
        .filters = &.{ "BitmapInto", "bitmap window" },
    });
    const bitmap_memory = b.addTest(.{
        .name = "zev-bitmap-memory-tests",
        .root_module = memory_mod,
        .filters = &.{"BitmapInto"},
    });
    b.step("test-bitmap", "Test whole-slice bitmap ranges, populations, compression and expansion").dependOn(&b.addRunArtifact(bitmap).step);
    b.step("test-bitmap-memory", "Verify bitmap operations against protected pages").dependOn(&b.addRunArtifact(bitmap_memory).step);
    const bitmap_compile = b.step("test-bitmap-compile", "Compile bitmap tests (including Linux/macOS guard pages) without execution");
    bitmap_compile.dependOn(&bitmap.step);
    // Other OSes skip the protected-page bodies. Do not require their libc
    // merely to compile the portable tests on this focused path.
    if (target.result.os.tag == .linux or target.result.os.tag == .macos)
        bitmap_compile.dependOn(&bitmap_memory.step);
    return .{ .core = core_step, .memory = memory_step };
}
