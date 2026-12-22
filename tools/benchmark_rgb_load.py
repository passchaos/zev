"""Compare x86 RGB deinterleaving against pinned Zev and Highway in one ELF."""
import argparse
import gzip
import json
import os
from pathlib import Path
import shutil
import statistics
import subprocess
import tempfile

from benchmark_minmax import previous_source, sha
from comparison.stats import paired


BASELINES = {
    16: "d89c48415f90b5f42dd33c4a9598e0df825989fd",
    32: "c5ccc75767bebe78dd7cb53646da301d74582194",
}
HIGHWAY = "cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66"
MODES = ("zev", "previous_a", "previous_b", "highway")
ELEMENT_BYTES = {"u8": 1, "u16": 2}
ROW_WIDTHS = (640, 768, 1920, 3840)
CACHE_WIDTHS = (16384, 65536, 262144, 1048576)


def run(repo, *command):
    return subprocess.check_output(command, cwd=repo, text=True, timeout=180)


def build(args, repo, directory):
    if run(repo, "git", "-C", args.highway, "rev-parse", "HEAD").strip() != HIGHWAY or run(
        repo, "git", "-C", args.highway, "status", "--porcelain", "--untracked-files=no"
    ):
        raise ValueError(f"use a clean Highway {HIGHWAY} checkout")

    revision, baseline = previous_source(repo, directory, args.baseline_ref)
    obj = directory / "highway.o"
    exe = args.output / "rgb-load"
    flags = ["-OReleaseFast", "-target", "x86_64-linux-gnu", "-mcpu=x86_64_v3"]
    commands = [
        [args.cxx, "-std=c++17", "-O3", "-DNDEBUG", "-march=x86-64-v3", "-fcf-protection=none",
         "-DHWY_DISABLE_PCLMUL_AES", "-DHWY_COMPILE_ONLY_STATIC", "-I", args.highway,
         "-c", "bench/interleaved/rgb_load.cc", "-o", obj],
        [args.zig, "build-exe", "-fllvm", "-lc", obj, *flags,
         "--dep", "zev", "--dep", "zev_previous", "-Mroot=bench/interleaved/rgb_load.zig",
         *flags, "-Mzev=src/root.zig", *flags, f"-Mzev_previous={baseline}",
         f"-femit-bin={directory / 'rgb-load'}", "--cache-dir", directory / "cache"],
    ]
    for command in commands:
        run(repo, *command)
    shutil.copy2(directory / "rgb-load", exe)
    return exe, revision, [[str(arg) for arg in command] for command in commands]


def measure(args, repo, exe, archive, dtype, length, offset, element_bytes):
    expected = None
    processes = []
    line_offsets = [offset * element_bytes] * 4
    for process in range(args.processes):
        rows = run(repo, exe, dtype, str(length), str(args.rounds), str(offset), str(args.vector_bytes)).splitlines()
        samples = list(map(json.loads, rows))
        if len(samples) != len(MODES) * args.rounds:
            raise ValueError("incomplete sample matrix")

        times = {mode: [] for mode in MODES}
        iterations = samples[0]["iterations"]
        for index, sample in enumerate(samples):
            round_no, position = divmod(index, len(MODES))
            order = position if round_no % 2 == 0 else len(MODES) - 1 - position
            mode = MODES[(round_no // 2 + order) % len(MODES)]
            if (sample["round"], sample["position"], sample["mode"]) != (round_no, position, mode):
                raise ValueError("invalid sample order")
            if iterations <= 0 or sample["iterations"] != iterations or sample["ns"] <= 0:
                raise ValueError("invalid sample duration or iterations")
            if (sample["vector_bytes"] != args.vector_bytes or
                    sample["line_offsets"] != line_offsets or not sample["output_verified"]):
                raise ValueError("vector width, alignment or output validation failed")
            if expected is None:
                expected = sample["output_sha256"]
            if sample["output_sha256"] != expected:
                raise ValueError("output digest drift")
            times[mode].append(sample["ns"] / iterations)
            record = dict(sample, dtype=dtype, length=length, element_offset=offset, process=process)
            archive.write((json.dumps(record) + "\n").encode())
        processes.append({
            "process": process,
            "median_ns": {mode: statistics.median(values) for mode, values in times.items()},
            "paired": {mode: paired(times[mode], times["zev"]) for mode in MODES if mode != "zev"},
            "aa": paired(times["previous_a"], times["previous_b"]),
        })
    medians = {mode: statistics.median(p["median_ns"][mode] for p in processes) for mode in MODES}
    print(dtype, length, offset, {mode: round(value, 2) for mode, value in medians.items()}, flush=True)
    return {
        "dtype": dtype, "length": length, "element_offset": offset, "vector_bytes": args.vector_bytes,
        "working_set_bytes": 6 * length * element_bytes, "output_sha256": expected,
        "median_ns": medians, "processes": processes,
    }


def compare(args, repo, directory):
    args.output.mkdir(parents=True)
    exe, revision, commands = build(args, repo, directory)
    sources = (
        "bench/interleaved/rgb_load.cc", "bench/interleaved/rgb_load.zig",
        "src/root.zig", "src/block.zig", "src/interleaved.zig", "src/interleaved/x86.zig",
        "src/intrinsics/x86_avx2.zig",
        "tools/benchmark_rgb_load.py", "tools/benchmark_minmax.py", "tools/comparison/stats.py",
    )
    result = {
        "schema": "zev.rgb-load/1", "cpu": args.cpu, "highway_commit": HIGHWAY,
        "vector_bytes": args.vector_bytes, "baseline_ref": args.baseline_ref, "baseline_commit": revision,
        "zev_head": run(repo, "git", "rev-parse", "HEAD").strip(),
        "zig": run(repo, args.zig, "version").strip(),
        "cxx": run(repo, args.cxx, "--version").splitlines()[0],
        "modes": MODES, "rounds": args.rounds, "processes_per_case": args.processes,
        "executable_sha256": sha(exe), "builds": commands,
        "source_sha256": {source: sha(repo / source) for source in sources}, "cases": [],
    }
    if not args.build_only:
        os.sched_setaffinity(0, {args.cpu})
        raw_path = args.output / "samples.ndjson.gz"
        with raw_path.open("wb") as raw, gzip.GzipFile(fileobj=raw, mode="wb", mtime=0) as archive:
            for dtype, element_bytes in ELEMENT_BYTES.items():
                if args.vector_bytes == 16 and dtype != "u8":
                    continue
                lanes = args.vector_bytes // element_bytes
                for length in (lanes, lanes + 1, *ROW_WIDTHS, *CACHE_WIDTHS):
                    for offset in (0, 1):
                        result["cases"].append(measure(args, repo, exe, archive, dtype, length, offset, element_bytes))
        result["sample_sha256"] = sha(raw_path)
    (args.output / "summary.json").write_text(json.dumps(result, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--highway", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--cpu", required=True, type=int)
    parser.add_argument("--rounds", default=16, type=int)
    parser.add_argument("--processes", default=5, type=int)
    parser.add_argument("--vector-bytes", default=32, type=int, choices=tuple(BASELINES),
                        help="16 runs RGB8 only, 32 runs RGB8 and RGB16")
    parser.add_argument("--baseline-ref", help="Git baseline ref (default d89c484 at 16 bytes, c5ccc75 at 32 bytes)")
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--cxx", default="g++")
    parser.add_argument("--build-only", action="store_true", help="emit the ELF without taking samples")
    args = parser.parse_args()
    args.output = args.output.resolve()
    args.highway = args.highway.resolve()
    if args.baseline_ref is None:
        args.baseline_ref = BASELINES[args.vector_bytes]
    cycle = 2 * len(MODES)
    if args.cpu not in os.sched_getaffinity(0) or args.rounds < cycle or args.rounds % cycle or args.processes < 1:
        parser.error(f"use an available CPU, positive processes and a positive multiple of {cycle} rounds")
    if args.output.exists():
        parser.error("--output must be a new directory")
    with tempfile.TemporaryDirectory(prefix="zev-rgb-load-") as directory:
        compare(args, Path(__file__).resolve().parents[1], Path(directory))


if __name__ == "__main__":
    main()
