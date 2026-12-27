const std = @import("std");

pub fn add(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const step = b.step("comparison-interleaved-artifact", "Install host-only RGBA comparison with real Highway and Fearless archives");
    const highway = b.option([]const u8, "interleaved-highway-archive", "Real Highway layout comparison archive");
    const fearless = b.option([]const u8, "interleaved-fearless-archive", "Real Fearless layout comparison archive");
    if (highway == null or fearless == null) {
        step.dependOn(&b.addFail("Supply real interleaved Highway and Fearless archives").step);
        return;
    }
    if (target.result.cpu.arch != b.graph.host.result.cpu.arch or target.result.os.tag != b.graph.host.result.os.tag)
        std.debug.panic("interleaved comparison requires a host target", .{});
    var query = target.query;
    query.cpu_model = .native;
    query.cpu_features_add = .empty;
    query.cpu_features_sub = .empty;
    const native = b.resolveTargetQuery(query);
    const zev = b.createModule(.{ .root_source_file = b.path("src/root.zig"), .target = native, .optimize = optimize });
    const examples = b.createModule(.{ .root_source_file = b.path("examples/interleaved.zig"), .target = native, .optimize = optimize, .imports = &.{.{ .name = "zev", .module = zev }} });
    const exe = b.addExecutable(.{ .name = "zev-interleaved-comparison", .root_module = b.createModule(.{ .root_source_file = b.path("bench/interleaved/main.zig"), .target = native, .optimize = optimize, .imports = &.{ .{ .name = "layout_examples", .module = examples }, .{ .name = "zev", .module = zev } } }), .use_llvm = true });
    exe.root_module.addObjectFile(.{ .cwd_relative = highway.? });
    exe.root_module.addObjectFile(.{ .cwd_relative = fearless.? });
    if (target.result.os.tag == .macos) {
        exe.root_module.linkSystemLibrary("c++", .{});
    } else {
        exe.root_module.link_libc = true;
        exe.root_module.linkSystemLibrary("unwind", .{});
    }
    exe.lto = .none;
    step.dependOn(&b.addInstallArtifact(exe, .{}).step);
}
