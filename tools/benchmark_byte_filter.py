"""Compare exact NEON byte compaction with portable Zev and real Highway."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path
import platform
import random
import statistics
import subprocess
import tempfile
import time

from comparison.build import text_size
from comparison.stats import paired, percentile


VORT = "e3146d052d12469dee4a54a6524ccc883a14225b"
HIGHWAY = "63b07a61fa8db942df81ef573bff4400c5442986"
MODES = ("scalar", "portable", "neon", "highway")


def sha(data):
    return hashlib.sha256(data).hexdigest()


def run(args, root, repo):
    def command(*argv, **kwargs):
        return subprocess.run(argv, cwd=repo, timeout=120, check=True, stdout=subprocess.PIPE, **kwargs).stdout

    if command("git", "-C", args.highway, "rev-parse", "HEAD").decode().strip() != HIGHWAY:
        raise RuntimeError(f"expected Highway {HIGHWAY}")
    obj = root / "highway.o"
    binary = root / "compare"
    flags = ("-OReleaseFast", "-target", "aarch64-macos", "-mcpu=baseline")
    builds = [
        ["clang++", "-std=c++17", "-O3", "-DNDEBUG", "-DHWY_COMPILE_ONLY_STATIC", "-mcpu=apple-m1",
         "-I" + str(args.highway.resolve()), "-c", "bench/byte_filter/highway.cc", "-o", str(obj)],
        [args.zig, "build-exe", "-fllvm", "-lc", *flags, str(obj), "--dep", "zev",
         "-Mroot=bench/byte_filter/main.zig", *flags, "-Mzev=src/root.zig",
         f"-femit-bin={binary}", "--cache-dir", str(root / "cache")],
    ]
    started = time.monotonic()
    for argv in builds:
        command(*argv)
    build_seconds = time.monotonic() - started
    sources = {}
    for version in (1, 2):
        path = f"src/lzfse/testdata/apple-zero-100k-v{version}.lzfse.hex"
        sources[path] = command("git", "-C", args.vort, "show", f"{VORT}:{path}")
    a, b = sources.values()
    rng = random.Random(0x5E7)
    mixed = bytes(rng.choice(b" \t\r\n" if rng.getrandbits(1) else b"0123456789abcdef") for _ in range(16384))
    cases = {
        **{f"prefix_{n}": (a[:n], n) for n in (7, 15, 16, 17, 31, 32, 33, 65)},
        "lzfse_v1": (a, len(a)), "lzfse_v2": (b, len(b)), "limited_v1": (a, 127),
        "exact_v1": (a, len(a.translate(None, b" \t\n\v\f\r"))),
        "replay_27k": (a * 16, len(a) * 16),
        "replay_13m": (a * 8192, len(a) * 8192),
        "half_kept": (mixed, len(mixed)), "none_kept": (b" " * 16384, 0),
        "all_kept": (b"0" * 16384, 16384),
    }
    raw, results = [], {}
    for name, (data, capacity) in cases.items():
        text = root / "text"
        text.write_bytes(data)
        processes = []
        for process in range(args.processes):
            output = command(binary, text, str(capacity), str(args.rounds), text=True)
            rows = list(map(json.loads, output.splitlines()))
            if len(rows) != args.rounds * len(MODES):
                raise RuntimeError("incomplete timings")
            samples = {mode: [] for mode in MODES}
            for i, record in enumerate(rows):
                round_no, position = divmod(i, len(MODES))
                mode = MODES[(round_no // 2 + (position if round_no % 2 == 0 else len(MODES) - 1 - position)) % len(MODES)]
                if (record["round"], record["mode"]) != (round_no, mode) or record["ns"] <= 0:
                    raise RuntimeError("invalid sample order")
                samples[mode].append(record["ns"] / record["iterations"])
                raw.append(dict(record, case=name, process=process))
            processes.append({
                "median_ns": {mode: statistics.median(v) for mode, v in samples.items()},
                "p95_ns": {mode: percentile(v, .95) for mode, v in samples.items()},
                "speedup": {mode: paired(samples[mode], samples["neon"]) for mode in MODES if mode != "neon"},
            })
        results[name] = {"input_sha256": sha(data), "bytes": len(data), "capacity": capacity,
                         "consumed": rows[-1]["consumed"], "written": rows[-1]["written"], "processes": processes}
        print(name, {mode: round(statistics.median(p["median_ns"][mode] for p in processes), 2) for mode in MODES},
              flush=True)
    encoded = "".join(json.dumps(record) + "\n" for record in raw).encode()
    archive = gzip.compress(encoded, mtime=0)
    args.output.mkdir(parents=True, exist_ok=False)
    (args.output / "samples.ndjson.gz").write_bytes(archive)
    (args.output / "compare").write_bytes(binary.read_bytes())
    (args.output / "summary.json").write_text(json.dumps({
        "schema": "zev.byte-filter/1", "host": platform.platform(),
        "cpu": command("sysctl", "-n", "machdep.cpu.brand_string", text=True).strip(),
        "zig": command(args.zig, "version", text=True).strip(),
        "clang": command("clang++", "--version", text=True).splitlines()[0],
        "vort": VORT, "highway": HIGHWAY,
        "vort_inputs": {path: sha(data) for path, data in sources.items()},
        "source_sha256": {path: sha((repo / path).read_bytes()) for path in (
            "src/ops/compact_neon.zig", "src/block.zig", "src/algorithms.zig", "tools/benchmark_byte_filter.py",
            "bench/byte_filter/main.zig", "bench/byte_filter/highway.cc")},
        "compilation_seconds": build_seconds, "builds": builds,
        "artifact_sha256": sha(binary.read_bytes()), "artifact_text_bytes": text_size(binary),
        "rounds": args.rounds, "raw_sha256": sha(encoded), "archive_sha256": sha(archive), "cases": results,
    }, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--vort", required=True, type=Path)
    parser.add_argument("--highway", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--processes", default=5, type=int)
    parser.add_argument("--rounds", default=16, type=int)
    args = parser.parse_args()
    if platform.system() != "Darwin" or platform.machine() != "arm64" or args.processes < 1 or args.rounds < 8 or args.rounds % 8:
        parser.error("use arm64 macOS, at least one process, and rounds in multiples of eight")
    with tempfile.TemporaryDirectory(prefix="zev-byte-filter-") as directory:
        run(args, Path(directory).resolve(), Path(__file__).resolve().parents[1])


if __name__ == "__main__":
    main()
