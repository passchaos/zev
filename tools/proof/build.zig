const std = @import("std");

pub fn build(b: *std.Build) void {
    const cross = b.option(bool, "x86-link", "Link x86-64 baseline + v3 only") orelse false;
    const base: std.Target.Query = if (cross)
        .{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .musl, .cpu_model = .baseline }
    else
        .{ .cpu_model = .baseline };
    const exe = b.addExecutable(.{
        .name = "link-proof",
        .root_module = b.createModule(.{
            .root_source_file = b.path("main.zig"),
            .target = b.resolveTargetQuery(base),
            .optimize = .ReleaseFast,
        }),
    });
    for ([_][]const u8{ "proof_base", "proof_alt" }, 0..) |name, i| {
        var query = base;
        if (i != 0) query.cpu_model = if (cross)
            .{ .explicit = &std.Target.x86.cpu.x86_64_v3 }
        else
            .native;
        const opts = b.addOptions();
        opts.addOption([]const u8, "symbol", name);
        const mod = b.createModule(.{
            .root_source_file = b.path("leaf.zig"),
            .target = b.resolveTargetQuery(query),
            .optimize = .ReleaseFast,
        });
        mod.addOptions("config", opts);
        exe.root_module.addObject(b.addObject(.{ .name = name, .root_module = mod }));
    }
    if (cross) {
        _ = exe.getEmittedBin();
        b.default_step.dependOn(&exe.step);
    } else {
        b.default_step.dependOn(&b.addRunArtifact(exe).step);
    }
}
