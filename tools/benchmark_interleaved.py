"""Build real library adapters and archive paired RGBA layout measurements."""
import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import statistics
import subprocess

from comparison.stats import paired, percentile


def detect_arch() -> str:
    raw = platform.machine().lower()
    if raw in {"arm64", "aarch64"}:
        return "arm64"
    if raw in {"x86_64", "amd64"}:
        return "x86_64"
    return raw


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--zig", type=Path, required=True)
    p.add_argument("--highway", type=Path, required=True)
    p.add_argument("--fearless", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True)
    p.add_argument("--processes", type=int, default=5)
    a = p.parse_args()
    if a.processes < 1:
        p.error("--processes must be positive")
    arch = detect_arch()
    if arch not in {"arm64", "x86_64"}:
        raise RuntimeError("current static adapter comparison requires AArch64 or x86_64")
    repo = Path(__file__).resolve().parents[1]
    a.output.mkdir(parents=True, exist_ok=True)
    arch_sources = (
        ["src/intrinsics/aarch64_memory.zig"]
        if arch == "arm64"
        else ["src/interleaved/x86.zig", "src/interleaved/x86_avx2.zig"]
    )
    sources = [
        "examples/interleaved.zig",
        "src/block.zig",
        "src/interleaved.zig",
        *arch_sources,
        "bench/interleaved/main.zig",
        "bench/interleaved/highway.cc",
        "bench/interleaved/fearless.rs",
        "src/build/interleaved_benchmark.zig",
        "tools/benchmark_interleaved.py",
    ]
    (a.output / "source.json").write_text(json.dumps({s: (repo / s).read_text() for s in sources}, indent=2) + "\n")
    builds = []

    def run(argv, cwd=repo, extra_env=None):
        env = None
        if extra_env:
            env = os.environ.copy()
            env.update(extra_env)
        r = subprocess.run([str(x) for x in argv], cwd=cwd, env=env, text=True, encoding="utf-8",
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        builds.append({"argv": [str(x) for x in argv], "cwd": str(cwd), "exit_code": r.returncode, "output": r.stdout})
        if r.returncode:
            (a.output / "builds.json").write_text(json.dumps(builds, indent=2) + "\n")
            raise RuntimeError(r.stdout)
        return r.stdout

    clangxx = shutil.which("clang++") or "/usr/lib/llvm-21/bin/clang++"
    cpu_flag = "-mcpu=native" if arch == "arm64" else "-march=native"
    hwy = a.output / "highway.o"
    run([clangxx, "-std=c++17", "-O3", "-DNDEBUG", "-fno-exceptions", "-fno-rtti", cpu_flag,
         "-DHWY_COMPILE_ONLY_STATIC=1", "-DHWY_DISABLE_PCLMUL_AES=1",
         "-I" + str(a.highway), "-c", repo / "bench/interleaved/highway.cc", "-o", hwy])
    crate = a.output / "fearless-adapter"
    crate.mkdir(exist_ok=True)
    (crate / "Cargo.toml").write_text(
        '[package]\nname="zev_layout_adapter"\nversion="0.0.0"\nedition="2024"\n'
        '[lib]\ncrate-type=["staticlib"]\npath="' + str(repo / "bench/interleaved/fearless.rs") + '"\n'
        '[dependencies]\nfearless_simd={path="' + str(a.fearless / "fearless_simd") + '"}\n'
        '[profile.release]\npanic="abort"\ncodegen-units=1\n'
    )
    rust_env = {"CARGO_ENCODED_RUSTFLAGS": "-Ctarget-cpu=native"}
    run(["cargo", "build", "--release", "--manifest-path", crate / "Cargo.toml", "--target-dir", crate / "target"],
        extra_env=rust_env)
    fs = crate / "target/release/libzev_layout_adapter.a"
    prefix = a.output / "artifacts"
    run([a.zig, "build", "comparison-interleaved-artifact", "-Doptimize=ReleaseFast",
         "-Dinterleaved-highway-archive=" + str(hwy), "-Dinterleaved-fearless-archive=" + str(fs),
         "-j1", "--summary", "all", "--cache-dir", a.output / "zig-cache", "--prefix", prefix])
    exe = prefix / "bin/zev-interleaved-comparison"
    (a.output / "builds.json").write_text(json.dumps(builds, indent=2) + "\n")
    modes = ["zig_auto", "zev", "interleaved", "packed_tail", "highway", "fearless"]
    by_length = {}
    for process in range(a.processes):
        r = subprocess.run([str(exe)], text=True, encoding="utf-8", stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
        rows = [json.loads(s) for s in r.stdout.splitlines()]
        with gzip.GzipFile(filename=str(a.output / f"process-{process}.jsonl.gz"), mode="wb", mtime=0) as f:
            f.write(r.stdout.encode())
        for meta in [x for x in rows if x["type"] == "metadata"]:
            length = meta["length"]
            assert meta["modes"] == modes
            samples = [x for x in rows if x["type"] == "sample" and x["length"] == length]
            assert len(samples) == len(modes) * meta["rounds"]
            for index, sample in enumerate(samples):
                round_index, position = divmod(index, len(modes))
                expected = (round_index + (position if round_index % 2 == 0 else len(modes) - 1 - position)) % len(modes)
                assert (sample["round"], sample["position"], sample["mode"]) == (round_index, position, modes[expected])
                assert sample["output_verified"] and sample["ns"] > 0
                assert sample["iterations"] == meta["iterations"]
                assert sample["result"] == length * sample["iterations"]
            values = {mode: [x["ns"] / x["iterations"] for x in samples if x["mode"] == mode] for mode in modes}
            data = by_length.setdefault(str(length), {"metadata": meta, "processes": []})
            data["processes"].append({"process": process,
                                      "timings": {m: {"median_ns": statistics.median(v), "p95_ns": percentile(v, .95)} for m, v in values.items()},
                                      "paired": {m + "/zev": paired(values[m], values["zev"]) for m in modes if m != "zev"}})
        print("archived process", process, flush=True)
    result = {"schema": "zev.interleaved-comparison/1", "status": "passed", "artifact_sha256": hashlib.sha256(exe.read_bytes()).hexdigest(),
              "toolchains": {"zig": run([a.zig, "version"]).strip(), "clang": run([clangxx, "--version"]).strip(),
                             "rust": run(["rustc", "--version"]).strip()},
              "highway_commit": run(["git", "rev-parse", "HEAD"], a.highway).strip(),
              "fearless_commit": run(["git", "rev-parse", "HEAD"], a.fearless).strip(), "host": platform.platform(),
              "lengths": by_length, "scope": "same noinline C ABI, native layout blocks, bytewise output checks and interleaved samples; no default policy promotion"}
    (a.output / "summary.json").write_text(json.dumps(result, indent=2) + "\n")
    (a.output / "builds.json").write_text(json.dumps(builds, indent=2) + "\n")
    print(json.dumps({k: {m: statistics.median(p['timings'][m]['median_ns'] for p in v['processes']) for m in modes}
                      for k, v in by_length.items()}, indent=2))


if __name__ == "__main__":
    main()
