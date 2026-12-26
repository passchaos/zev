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


def text_size(path, objdump=None):
    objdump = objdump or shutil.which("llvm-objdump") or "/Library/Developer/CommandLineTools/usr/bin/llvm-objdump"
    output = subprocess.check_output([objdump, "--section-headers", str(path)], text=True)
    sections = []
    for line in output.splitlines():
        match = re.match(r"\s*\d+\s+(\S+)\s+([0-9a-fA-F]+)\s+", line)
        if match and (match[1] == "__text" or match[1] == ".text" or match[1].startswith(".text.")):
            sections.append(int(match[2], 16))
    if not sections:
        raise RuntimeError("no executable text sections found")
    return sum(sections)


def build(repo, directory, highway, fearless, zig, clang, cargo, prefer_from=None, workload="count", audit_python=None, vort=None, lexical_replay=False):
    if workload not in {"count", "lexical", "crc"}:
        raise ValueError("unknown comparison workload")
    if workload == "lexical" and prefer_from is not None and not lexical_replay:
        raise ValueError(workload + " policy has not been calibrated")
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

    baseline_flag = "-mcpu=generic" if os.uname().machine in {"arm64", "aarch64"} else "-march=x86-64"
    if workload == "crc" and os.uname().sysname == "Darwin" and os.uname().machine in {"arm64", "aarch64"}:
        baseline_flag = "-mcpu=apple-m1"  # stock Zig's AArch64 macOS deployment floor
    flags = [clang, "-std=c++17", "-O3", "-DNDEBUG", "-fno-exceptions", "-fno-rtti", "-fno-lto", "-fno-fast-math", "-ffp-contract=off",
             baseline_flag,
             "-I" + str(highway), "-I" + str(repo / "bench/comparison")]
    objects = []
    highway_source = repo / {"count": "bench/comparison/highway.cc", "lexical": "bench/comparison/lexical_highway.cc", "crc": "bench/comparison/crc/highway.cc"}[workload]
    for source, name in [(highway_source, "highway.o"),
                         (highway / "hwy/targets.cc", "targets.o"), (highway / "hwy/abort.cc", "abort.o")]:
        output = directory / name
        command(flags + ["-c", str(source), "-o", str(output)])
        objects.append(output)
    archive = directory / "highway.a"
    command(["ar", "rcs", str(archive)] + [str(path) for path in objects])
    native = directory / "highway-native.o"
    native_flags = [flag for flag in flags if flag != baseline_flag]
    native_flags += ["-mcpu=native" if os.uname().machine in {"arm64", "aarch64"} else "-march=native"]
    command(native_flags + ["-DHWY_COMPILE_ONLY_STATIC", "-DZEV_HWY_NATIVE_STATIC", "-DZEV_HWY_NAMESPACE=zev_highway_native",
                            "-c", str(highway_source), "-o", str(native)])
    rust_archive = None
    if workload != "crc":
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
    steps = ["comparison-artifact", "comparison-size-artifacts"] if workload == "count" else [f"comparison-{workload}-artifact", f"comparison-{workload}-size-artifacts"]
    audit_args = []
    if audit_python:
        if workload not in {"lexical", "crc"}: raise ValueError("this comparison audit supports lexical and CRC consumers")
        steps.append(f"comparison-{workload}-audit")
        audit_args = ["-Daudit-python=" + audit_python]
    rust_args = ["-Dcomparison-fearless-archive=" + str(rust_archive)] if rust_archive else []
    vort_args = ["-Dcomparison-vort-checksum=" + str(vort / "src/checksum.zig")] if vort else []
    replay_args = ["-Dcomparison-lexical-replay"] if lexical_replay else []
    command([zig, "build", *steps, "-Doptimize=ReleaseFast", "-j1", "--summary", "all",
             "-Dcomparison-highway-archive=" + str(archive), "-Dcomparison-highway-native=" + str(native),
             *rust_args, *vort_args, *replay_args, "--prefix", str(prefix),
             "--build-file", str(project / "build.zig"), "--cache-dir", str(directory / "zig-cache"), *audit_args], env=zig_env)
    executable = prefix / ("bin/zev-workload-comparison" if workload == "count" else f"bin/zev-{workload}-comparison")
    snapshots = directory / "snapshots"
    snapshots.mkdir(exist_ok=True)
    digest = sha(executable)
    snapshot = snapshots / (executable.name + "-" + digest)
    if not snapshot.exists(): shutil.copy2(executable, snapshot)
    metadata = {"commands": records, "artifact": str(snapshot), "artifact_sha256": digest, "workload": workload,
                "foreign": {"highway": sha(archive), "highway_native": sha(native), "fearless": sha(rust_archive) if rust_archive else "not_run: no CRC adapter"},
                "cache": "isolated Zig local cache and shared global cache; local Cargo target per build directory"}
    if vort:
        metadata["vort"] = {"commit": subprocess.check_output(["git", "-C", str(vort), "rev-parse", "HEAD"], text=True).strip(),
                            "files": {path: sha(vort / path) for path in ("src/checksum.zig", "src/checksum/adler.zig", "src/cpu_features.zig")}}
    sources = set(subprocess.check_output(["git", "ls-files", "-co", "--exclude-standard"], cwd=repo, text=True).splitlines())
    metadata["source_file_sha256"] = {path: sha(repo / path) for path in sorted(sources)
                                      if Path(path).suffix in {".zig", ".zon", ".rs", ".cc", ".py"}}
    if rust_archive:
        metadata["cargo_lock"] = {"sha256": sha(rust / "Cargo.lock"), "text": (rust / "Cargo.lock").read_text()}
    metadata["isa_audit"] = ("isolated Zev direct/auto consumers passed" if workload == "crc" else "isolated Zev direct/runtime consumers passed") if audit_python else "not_run"
    metadata["sizes"] = {"benchmark_text": text_size(executable)}
    stem = "zev-size-" if workload == "count" else f"zev-{workload}-size-"
    second = "auto" if workload == "crc" else "runtime"
    direct, runtime = [prefix / ("bin/" + stem + mode) for mode in ["direct", second]]
    metadata["sizes"].update({"direct_text": text_size(direct), second + "_text": text_size(runtime),
                              second + "_text_delta": text_size(runtime) - text_size(direct),
                              "direct_execution": command([str(direct)]), second + "_execution": command([str(runtime)])})
    if (vort or lexical_replay) and audit_python:
        audited = {}
        digests = {sha(direct): "direct", sha(runtime): second}
        for path in sorted((directory / "zig-cache" / "o").glob("*/instruction_audit.json")):
            report = json.loads(path.read_text())
            if report.get("artifact_sha256") in digests:
                audited[digests[report["artifact_sha256"]]] = report
        if set(audited) != {"direct", second}:
            raise RuntimeError("missing ISA report for the exact comparison consumer")
        metadata["consumer_audits"] = audited
    (directory / "build.json").write_text(json.dumps(metadata, indent=2) + "\n")
    return snapshot, metadata
