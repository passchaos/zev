"""Exercise the public build API from an independent Zig package."""
import argparse
import json
import os
import re
from pathlib import Path
import subprocess
import tempfile


BUILD = r'''
const std = @import("std");
const zev = @import("zev");
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dep = b.dependency("zev", .{ .target = target, .optimize = optimize });
    const helper = b.createModule(.{ .root_source_file = b.path("helper/root.zig"), .target = target, .optimize = optimize });
    const imports: []const std.Build.Module.Import = &.{.{ .name = "helper", .module = helper }};
    const api = API;
    const options: zev.KernelOptions = .{ .name = "text", .source = b.path("kernels.zig"), .target = target,
        .optimize = optimize, .mode = MODE, .observe_calls = true, .imports = imports };
    const text = zev.addKernels(b, dep, options, api);
    const same = zev.addKernels(b, dep, options, api);
    if (same != text) @panic("identical registration did not reuse its module");
    EXTRA
    const other = zev.addKernels(b, dep, .{ .name = "text", .namespace = "other",
        .source = b.path("kernels.zig"), .target = target, .optimize = optimize, .imports = imports }, api);
    const exe = b.addExecutable(.{ .name = "consumer", .root_module = b.createModule(.{
        .root_source_file = b.path("main.zig"), .target = target, .optimize = optimize,
        .imports = &.{ .{ .name = "text", .module = text }, .{ .name = "other", .module = other },
            .{ .name = "zev", .module = dep.module("zev") } },
    }) });
    b.default_step.dependOn(&b.addRunArtifact(exe).step);
}
'''

API = '''.{ .countStarts = .{ .signature = fn ([]const u8) usize, .length_arg = 0,
    .cases = .{ .{ .profile = .x86_v3, .prefer_from = 64 }, .{ .profile = .arm_i8mm, .prefer_from = 64 } } } }'''

SOURCE = r'''
const z = @import("zev");
const helper = @import("helper");
pub fn countStarts(bytes: []const u8) usize { return z.countIf(u8, bytes, starts) + helper.zero; }
pub fn starts(comptime D: type, x: D.V) D.Mask { return D.ne(x & D.splat(0xc0), D.splat(0x80)); }
'''

MAIN = r'''
const std = @import("std");
const z = @import("zev");
const text = @import("text");
const other = @import("other");
fn starts(comptime D: type, x: D.V) D.Mask { return D.ne(x & D.splat(0xc0), D.splat(0x80)); }
pub fn main(init: std.process.Init) !void {
    const plan = try text.resolve(init.io, .{ .pick = .available });
    const second = try other.resolve(init.io, .{});
    const input: [129]u8 = @splat(1);
    const selected = plan.explain(.countStarts, input.len).selected;
    const before = text.observed(.countStarts, selected);
    if (plan.countStarts(&input) != 129) return error.BadKernel;
    if (text.observed(.countStarts, selected) != before + 1) return error.WrongObservedEntry;
    if (text.direct.countStarts(&input) != 129 or second.countStarts(&input) != 129) return error.BadDirect;
    if (z.countIf(u8, &input, starts) != 129) return error.BadSharedModule;
    std.debug.print("external package mode={s} reason={s} selected={s} observed=1\n", .{
        @tagName(text.Manifest.mode), @tagName(text.Manifest.reason), @tagName(selected) });
    std.debug.print("build_id={s}\n", .{text.build_id});
}
'''


def execute(zig, directory, args, expected=None):
    result = subprocess.run([zig, "build", "-j1", "--summary", "all", *args], cwd=directory,
                            text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
    if expected is None:
        if result.returncode:
            raise RuntimeError(result.stdout[-10000:])
        print(result.stdout.strip(), flush=True)
    elif result.returncode == 0 or expected not in result.stdout:
        raise RuntimeError(f"expected rejection {expected!r}, exit={result.returncode}\n{result.stdout[-10000:]}")
    return result.stdout


def build_text(api=API, mode=".auto", extra=""):
    return BUILD.replace("API", api).replace("MODE", mode).replace("EXTRA", extra)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--zig", required=True)
    parser.add_argument("--repo", required=True)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="zev-consumer-", dir=Path(args.repo).resolve().parent) as temporary:
        directory = Path(temporary)
        # Zig package dependencies require paths relative to the consumer root.
        path = json.dumps(os.path.relpath(Path(args.repo).resolve(), directory.resolve()), ensure_ascii=False)
        (directory / "build.zig.zon").write_text('.{ .name = .kernel_consumer, .version = "0.0.0", '
            '.fingerprint = 0x0a66cf0a904649a3, .minimum_zig_version = "0.16.0", '
            f'.dependencies = .{{ .zev = .{{ .path = {path} }} }}, .paths = .{{ "" }} }}')
        (directory / "kernels.zig").write_text(SOURCE)
        (directory / "helper").mkdir()
        (directory / "helper/root.zig").write_text("pub const zero: usize = 0;\n")
        (directory / "main.zig").write_text(MAIN)
        (directory / "build.zig").write_text(build_text())
        execute(args.zig, directory, [])
        baseline = execute(args.zig, directory, ["-Dcpu=baseline"])
        def identity(output):
            return re.search(r"build_id=([0-9a-f]{64})", output).group(1)
        unchanged = execute(args.zig, directory, ["-Dcpu=baseline"])
        if identity(unchanged) != identity(baseline):
            raise RuntimeError("unchanged build identity was unstable")
        (directory / "build.zig").write_text(build_text(api=API.replace("prefer_from = 64", "prefer_from = 128")))
        cached = execute(args.zig, directory, ["-Dcpu=baseline"])
        objects = [line for line in cached.splitlines() if "compile obj zev-" in line and "more reused" not in line]
        if (not objects and "mode=runtime" in cached) or any("cached" not in line and "reused" not in line for line in objects):
            raise RuntimeError("changing only performance cuts recompiled kernel objects\n" + cached)
        print("external performance-only change reused kernel objects: " + ("passed" if objects else "not applicable to direct target"), flush=True)
        if identity(cached) == identity(baseline):
            raise RuntimeError("changed plan did not change build identity")
        (directory / "helper/root.zig").write_text("pub const zero: usize = 0;\n// dependency provenance changed\n")
        dependency = execute(args.zig, directory, ["-Dcpu=baseline"])
        if identity(dependency) == identity(cached):
            raise RuntimeError("dependency source change was absent from build identity")
        print("external stable identity and dependency identity changes: passed", flush=True)
        cases = [
            ("native_runtime", build_text(mode=".runtime"), ["-Dcpu=native"], "zev runtime unavailable: native_target"),
            ("no_candidates", build_text(api='.{ .countStarts = .{ .signature = fn ([]const u8) usize, .cases = .{} } }', mode=".runtime"), ["-Dcpu=baseline"], "zev runtime unavailable: " + ("unsupported_platform" if "reason=unsupported_platform" in baseline else "no_candidates")),
            ("duplicate_profile", build_text(api='.{ .countStarts = .{ .signature = fn ([]const u8) usize, .cases = .{ .{ .profile = .x86_v3 }, .{ .profile = .x86_v3 } } } }'), [], "duplicate profile x86_v3"),
            ("unknown_profile", build_text(api='.{ .countStarts = .{ .signature = fn ([]const u8) usize, .cases = .{ .{ .profile = .imaginary } } } }'), [], "imaginary"),
            ("missing_length", build_text(api='.{ .countStarts = .{ .signature = fn ([]const u8) usize, .cases = .{ .{ .profile = .x86_v3, .requires_len = 128 } } } }'), [], "length_arg is required"),
            ("bad_length_argument", build_text(api='.{ .countStarts = .{ .signature = fn ([]const u8) usize, .length_arg = 1, .cases = .{} } }'), [], "length_arg must name a slice"),
            ("different_registration", build_text(extra='const bad = zev.addKernels(b, dep, .{ .name = "text", .source = b.path("kernels.zig"), .target = target, .optimize = optimize, .mode = .direct }, api); _ = bad;'), [], "different configuration"),
            ("different_backend", build_text(extra='const bad = zev.addKernels(b, dep, .{ .name = "text", .source = b.path("kernels.zig"), .target = target, .optimize = optimize, .object_backend = .llvm, .observe_calls = true, .imports = imports }, api); _ = bad;'), [], "different configuration"),
        ]
        if "mode=runtime" in baseline:
            cases.append(("missing_object", build_text(extra="text.link_objects.clearRetainingCapacity();"), ["-Dcpu=baseline"], "zev_abi1_"))
        for name, source, flags, expected in cases:
            (directory / "build.zig").write_text(source)
            execute(args.zig, directory, flags, expected)
            print(f"external negative {name}: passed", flush=True)


if __name__ == "__main__":
    main()
