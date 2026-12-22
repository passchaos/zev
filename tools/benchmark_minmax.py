"""Compare integer extrema on AV1 block sizes and vector boundaries."""
import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path
import statistics
import subprocess
import tempfile

from comparison.stats import paired


HIGHWAY = "cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66"
MODES = ("scalar", "highway", "highway2", "highway4", "zev_native")
PREVIOUS_MODES = ("previous_a", "previous_b")
ELEMENT_BYTES = {"i32": 4, "u8": 1, "u16": 2}
SIZES = (1, 4, 7, 8, 9, 15, 16, 17, 31, 32, 33, 63, 64, 65, 128, 256, 512, 1024, 4096, 65536)


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def previous_source(repo, directory, ref):
    if ref is None:
        stub = directory / "previous.zig"
        stub.write_text("")
        return None, stub
    revision = subprocess.check_output(
        ["git", "rev-parse", "--verify", "--end-of-options", ref + "^{commit}"], cwd=repo, text=True).strip()
    data = subprocess.check_output(["git", "archive", revision, "src"], cwd=repo)
    previous = directory / "previous"
    previous.mkdir()
    subprocess.run(["tar", "-xf", "-", "-C", previous], input=data, check=True)
    return revision, previous / "src/root.zig"


def compare(args, directory, repo):
    def run(*argv):
        return subprocess.check_output(argv, cwd=repo, text=True, timeout=120)

    if run("git", "-C", args.highway, "rev-parse", "HEAD").strip() != HIGHWAY or run(
            "git", "-C", args.highway, "status", "--porcelain", "--untracked-files=no"):
        raise ValueError(f"use a clean Highway {HIGHWAY} checkout")
    obj = directory / "highway.o"
    exe = directory / "extrema"
    revision, baseline = previous_source(repo, directory, args.baseline_ref)
    modes = MODES + PREVIOUS_MODES if revision else MODES
    lengths = sorted(set(SIZES).union(range(1, 34))) if revision else SIZES
    flags = ["-OReleaseFast", "-target", "x86_64-linux-gnu", "-mcpu=x86_64_v3"]
    builds = [
        [args.cxx, "-std=c++17", "-O3", "-DNDEBUG", "-march=x86-64-v3", "-fcf-protection=none",
         "-DHWY_DISABLE_PCLMUL_AES", "-DHWY_COMPILE_ONLY_STATIC", "-I", str(args.highway.resolve()),
         "-c", "bench/extrema/highway.cc", "-o", str(obj)],
        [args.zig, "build-exe", "-fllvm", "-lc", str(obj), *flags, "--dep", "zev", "--dep", "zev_previous",
         "-Mroot=bench/extrema/main.zig", *flags, "-Mzev=src/root.zig", *flags, f"-Mzev_previous={baseline}", f"-femit-bin={exe}",
         "--cache-dir", str(directory / "cache")],
    ]
    for command in builds:
        run(*command)
    os.sched_setaffinity(0, {args.cpu})
    args.output.mkdir(parents=True)
    result = {"schema": "zev.integer-extrema/1", "cpu": args.cpu, "highway": HIGHWAY, "modes": modes,
              "zig": run(args.zig, "version").strip(), "cxx": run(args.cxx, "--version").splitlines()[0],
              "executable_sha256": sha(exe), "builds": builds, "rounds": args.rounds,
              "processes_per_case": args.processes, "element_offset": args.element_offset, "cases": []}
    if revision:
        result["baseline_commit"] = revision
    raw_path = args.output / "samples.ndjson.gz"
    with raw_path.open("wb") as raw, gzip.GzipFile(fileobj=raw, mode="wb", mtime=0) as archive:
        for dtype, element_bytes in ELEMENT_BYTES.items():
            for length in lengths:
                processes = []
                expected = None
                for process in range(args.processes):
                    samples = list(map(json.loads, run(exe, dtype, str(length), str(args.rounds), str(args.element_offset)).splitlines()))
                    if len(samples) != len(modes) * args.rounds:
                        raise ValueError("incomplete sample matrix")
                    times = {name: [] for name in modes}
                    for i, sample in enumerate(samples):
                        round_no, pos = divmod(i, len(modes))
                        mode = modes[(round_no // 2 + (pos if round_no % 2 == 0 else len(modes) - 1 - pos)) % len(modes)]
                        if (sample["round"], sample["mode"]) != (round_no, mode) or min(sample["iterations"], sample["ns"]) <= 0:
                            raise ValueError("invalid sample ordering or duration")
                        if sample["line_offset"] != args.element_offset * element_bytes % 64:
                            raise ValueError("input alignment drift")
                        extrema = (sample["minimum"], sample["maximum"])
                        if expected is None:
                            expected = extrema
                        if extrema != expected or extrema[0] > extrema[1]:
                            raise ValueError("inconsistent extrema across samples")
                        times[mode].append(sample["ns"] / sample["iterations"])
                        archive.write((json.dumps(dict(sample, dtype=dtype, length=length, process=process)) + "\n").encode())
                    report = {"median_ns": {mode: statistics.median(values) for mode, values in times.items()},
                              "paired": {mode: paired(times[mode], times["zev_native"]) for mode in modes if mode != "zev_native"}}
                    if revision:
                        report["aa"] = paired(times["previous_a"], times["previous_b"])
                    processes.append(report)
                result["cases"].append({"dtype": dtype, "length": length, "processes": processes})
                print(dtype, length, {m: round(statistics.median(p["median_ns"][m] for p in processes), 2) for m in modes}, flush=True)
    result["sample_sha256"] = sha(raw_path)
    sources = ("src/reduce.zig", "src/block.zig", "src/root.zig", "bench/extrema/main.zig",
               "bench/extrema/highway.cc", "tools/benchmark_minmax.py", "tools/comparison/stats.py")
    result["source_sha256"] = {p: sha(repo / p) for p in sources}
    (args.output / "summary.json").write_text(json.dumps(result, indent=2) + "\n")
    (args.output / "extrema").write_bytes(exe.read_bytes())


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--highway", required=True, type=Path)
    p.add_argument("--output", required=True, type=Path)
    p.add_argument("--cpu", required=True, type=int)
    p.add_argument("--baseline-ref", help="pair against an earlier Git revision and measure duplicate baseline noise")
    p.add_argument("--rounds", type=int)
    p.add_argument("--processes", default=5, type=int)
    p.add_argument("--element-offset", default=1, type=int, help="offset from a 64-byte boundary in elements")
    p.add_argument("--zig", default="zig")
    p.add_argument("--cxx", default="g++")
    args = p.parse_args()
    cycle = 2 * (len(MODES) + (len(PREVIOUS_MODES) if args.baseline_ref else 0))
    if args.rounds is None:
        args.rounds = 2 * cycle
    if args.cpu not in os.sched_getaffinity(0) or args.rounds < cycle or args.rounds % cycle or args.processes < 1:
        p.error(f"use a CPU in the affinity mask, positive processes and a positive multiple of {cycle} rounds")
    if args.element_offset < 0:
        p.error("element offset must be nonnegative")
    with tempfile.TemporaryDirectory(prefix="zev-extrema-") as directory:
        compare(args, Path(directory), Path(__file__).resolve().parents[1])


if __name__ == "__main__":
    main()
