"""Build real comparison libraries; every compiler invocation uses argv lists."""
from pathlib import Path
import hashlib
import json
import os
import re
import shutil
import subprocess
import time


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def text_size(path):
    objdump = shutil.which("llvm-objdump") or "/Library/Developer/CommandLineTools/usr/bin/llvm-objdump"
    output = subprocess.check_output([objdump, "--section-headers", str(path)], text=True)
    sections = []
    for line in output.splitlines():
        match = re.match(r"\s*\d+\s+(\S+)\s+([0-9a-fA-F]+)\s+", line)
        if match and (match[1] == "__text" or match[1] == ".text" or match[1].startswith(".text.")):
            sections.append(int(match[2], 16))
    if not sections:
        raise RuntimeError("no executable text sections found")
    return sum(sections)


def build(repo, directory, highway, fearless, zig, clang, cargo, prefer_from=None):
    directory.mkdir(parents=True, exist_ok=True)
    records = []

    def command(argv, env=None):
        started = time.monotonic()
        result = subprocess.run(argv, cwd=repo, env=env, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        records.append({"argv": [str(arg) for arg in argv], "seconds": time.monotonic() - started,
                        "exit_code": result.returncode, "output": result.stdout})
        if result.returncode:
            (directory / "build.json").write_text(json.dumps(records, indent=2) + "\n")
            raise RuntimeError(result.stdout)
        return result.stdout

    flags = [clang, "-std=c++17", "-O3", "-DNDEBUG", "-fno-exceptions", "-fno-rtti", "-fno-lto",
             "-mcpu=generic" if os.uname().machine in {"arm64", "aarch64"} else "-march=x86-64",
             "-I" + str(highway), "-I" + str(repo / "bench/comparison")]
    objects = []
    for source, name in [(repo / "bench/comparison/highway.cc", "highway.o"),
                         (highway / "hwy/targets.cc", "targets.o"), (highway / "hwy/abort.cc", "abort.o")]:
        output = directory / name
        command(flags + ["-c", str(source), "-o", str(output)])
        objects.append(output)
    archive = directory / "highway.a"
    command(["ar", "rcs", str(archive)] + [str(path) for path in objects])
    native = directory / "highway-native.o"
    native_flags = [flag for flag in flags if flag not in {"-mcpu=generic", "-march=x86-64"}]
    native_flags += ["-mcpu=native" if os.uname().machine in {"arm64", "aarch64"} else "-march=native"]
    command(native_flags + ["-DHWY_COMPILE_ONLY_STATIC", "-DZEV_HWY_NATIVE_STATIC", "-DZEV_HWY_NAMESPACE=zev_highway_native",
                            "-c", str(repo / "bench/comparison/highway.cc"), "-o", str(native)])
    rust = directory / "rust"
    rust.mkdir(exist_ok=True)
    manifest = "\n".join(['[package]', 'name="zev_fearless_comparison"', 'version="0.0.0"', 'edition="2024"',
                          '[lib]', 'path=' + json.dumps(str(repo / 'bench/comparison/fearless.rs')), 'crate-type=["staticlib"]',
                          '[dependencies]', 'fearless_simd={path=' + json.dumps(str(fearless / 'fearless_simd')) + '}',
                          '[profile.release]', 'opt-level=3', 'codegen-units=1', 'lto=false', 'panic="abort"', ''])
    (rust / "Cargo.toml").write_text(manifest)
    rust_env = dict(os.environ, RUSTFLAGS="-C target-cpu=generic")
    command([cargo, "build", "--release", "--manifest-path", str(rust / "Cargo.toml")], env=rust_env)
    rust_archive = rust / "target/release/libzev_fearless_comparison.a"
    prefix = directory / "install"
    zig_env = dict(os.environ, TRAE_ZIG_GUARD_DISABLED="1")
    project = directory / "project"
    project.mkdir(exist_ok=True)
    for source in repo.iterdir():
        if source.name.startswith(".") or source.name in {"build.zig", "zig-out"}: continue
        destination = project / source.name
        if not destination.exists(): destination.symlink_to(source, target_is_directory=source.is_dir())
    base = project / "base_build.zig"
    if not base.exists(): base.symlink_to(repo / "build.zig")
    value = "null" if prefer_from is None else str(prefer_from)
    (project / "build.zig").write_text('const std = @import("std");\npub fn build(b: *std.Build) void { @import("base_build.zig").buildWithComparisonPreference(b, ' + value + '); }\n')
    command([zig, "build", "comparison-artifact", "comparison-size-artifacts", "-Doptimize=ReleaseFast", "-j1", "--summary", "all",
             "-Dcomparison-highway-archive=" + str(archive), "-Dcomparison-highway-native=" + str(native),
             "-Dcomparison-fearless-archive=" + str(rust_archive), "--prefix", str(prefix),
             "--build-file", str(project / "build.zig"), "--cache-dir", str(directory / "zig-cache")], env=zig_env)
    executable = prefix / "bin/zev-workload-comparison"
    snapshots = directory / "snapshots"
    snapshots.mkdir(exist_ok=True)
    digest = sha(executable)
    snapshot = snapshots / ("zev-workload-comparison-" + digest)
    if not snapshot.exists(): shutil.copy2(executable, snapshot)
    metadata = {"commands": records, "artifact": str(snapshot), "artifact_sha256": digest,
                "foreign": {"highway": sha(archive), "highway_native": sha(native), "fearless": sha(rust_archive)},
                "cache": "isolated Zig local cache and shared global cache; local Cargo target per build directory"}
    direct, runtime = [prefix / ("bin/zev-size-" + mode) for mode in ["direct", "runtime"]]
    metadata["sizes"] = {"benchmark_text": text_size(executable), "direct_text": text_size(direct),
                         "runtime_text": text_size(runtime), "runtime_text_delta": text_size(runtime) - text_size(direct),
                         "direct_execution": command([str(direct)]), "runtime_execution": command([str(runtime)])}
    (directory / "build.json").write_text(json.dumps(metadata, indent=2) + "\n")
    return snapshot, metadata
