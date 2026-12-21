const std = @import("std");
pub fn add(b: *std.Build) void {
    const sources = b.addSystemCommand(&.{"python3"});
    sources.addFileArg(b.path("tools/check_proof_sources.py"));
    for ([_][]const u8{ "docs/design.md", "tools/proof/build.zig", "tools/proof/main.zig", "tools/proof/leaf.zig" }) |path| sources.addFileInput(b.path(path));
    const native = b.addSystemCommand(&.{ b.graph.zig_exe, "build", "--build-file" });
    native.addFileArg(b.path("tools/proof/build.zig"));
    native.addArgs(&.{ "-j1", "--summary", "all" });
    for ([_][]const u8{ "tools/proof/main.zig", "tools/proof/leaf.zig" }) |path| native.addFileInput(b.path(path));
    native.step.dependOn(&sources.step);
    b.step("test-proof", "Run the exact stock Zig multi-object appendix program").dependOn(&native.step);
    const cross = b.addSystemCommand(&.{ b.graph.zig_exe, "build", "--build-file" });
    cross.addFileArg(b.path("tools/proof/build.zig"));
    cross.addArgs(&.{ "-Dx86-link", "-j1", "--summary", "all" });
    for ([_][]const u8{ "tools/proof/main.zig", "tools/proof/leaf.zig" }) |path| cross.addFileInput(b.path(path));
    cross.step.dependOn(&sources.step);
    b.step("test-proof-cross", "Cross-link the appendix baseline/v3 objects without executing them").dependOn(&cross.step);
}
