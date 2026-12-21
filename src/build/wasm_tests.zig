const std = @import("std");
pub const Steps = struct { compile: *std.Build.Step, run: *std.Build.Step };

pub fn add(b: *std.Build, optimize: std.builtin.OptimizeMode) Steps {
    const runner = b.option([]const u8, "wasm-runner", "Wasmtime command for separate scalar/SIMD module execution") orelse "wasmtime";
    const compile = b.step("test-wasm-compile", "Compile separate scalar and SIMD128 WASI test modules");
    const run = b.step("test-wasm", "Execute scalar/SIMD modules and reject SIMD before instantiation when disabled");
    const artifacts = b.step("wasm-artifacts", "Install separate scalar and SIMD128 WASI modules");
    var modules: [2]*std.Build.Step.Compile = undefined;
    for ([_]bool{ false, true }, 0..) |simd, index| {
        const name = if (simd) "simd" else "scalar";
        const target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .wasi, .abi = .musl, .cpu_features_add = if (simd) std.Target.wasm.featureSet(&.{.simd128}) else .empty });
        const tests = b.addTest(.{ .name = b.fmt("zev-wasm32-wasi-{s}-tests", .{name}), .root_module = b.createModule(.{
            .root_source_file = b.path("src/root.zig"),
            .target = target,
            .optimize = optimize,
        }) });
        modules[index] = tests;
        compile.dependOn(&tests.step);
        b.step(b.fmt("test-wasm-{s}-compile", .{name}), b.fmt("Compile the {s} WASI module", .{name})).dependOn(&tests.step);
        const execute = b.addSystemCommand(&.{ runner, "run" });
        if (!simd) execute.addArgs(&.{ "-W", "simd=n", "-W", "relaxed-simd=n" });
        execute.addArtifactArg(tests);
        b.step(b.fmt("test-wasm-{s}", .{name}), b.fmt("Run the {s} WASI module", .{name})).dependOn(&execute.step);
        artifacts.dependOn(&b.addInstallArtifact(tests, .{}).step);
    }
    const check = b.addSystemCommand(&.{"python3"});
    check.addFileArg(b.path("tools/check_wasm_modules.py"));
    check.addArgs(&.{ "--runner", runner, "--scalar" });
    check.addArtifactArg(modules[0]);
    check.addArg("--simd");
    check.addArtifactArg(modules[1]);
    check.addArgs(&.{ "--optimize", @tagName(optimize) });
    check.addArg("--output");
    _ = check.addOutputFileArg("wasm_execution.json");
    run.dependOn(&check.step);
    return .{ .compile = compile, .run = run };
}
