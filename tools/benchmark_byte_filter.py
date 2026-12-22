"""Compare exact byte compaction with portable Zev and real Highway."""
import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path
import platform
import random
import shutil
import statistics
import subprocess
import tempfile
import time

from comparison.build import text_size
from comparison.stats import paired, percentile


VORT = "e3146d052d12469dee4a54a6524ccc883a14225b"
HIGHWAY = "63b07a61fa8db942df81ef573bff4400c5442986"
HIGHWAY_X86 = "cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66"
ZEV_BEFORE = "f19b3876e9b68dab67d0a160f57b23e0922c7734"
MODES = ("scalar", "portable", "neon", "highway")
X86_MODES = ("scalar", "portable", "adaptive", "highway", "highway32", "highway32_scratch")


def sha(data):
    return hashlib.sha256(data).hexdigest()


def run(args, root, repo):
    def command(*argv, **kwargs):
        return subprocess.run(argv, cwd=repo, timeout=120, check=True, stdout=subprocess.PIPE, **kwargs).stdout

    x86 = platform.system() == "Linux"
    modes = X86_MODES if x86 else MODES
    if args.aa:
        modes += ("portable_b",)
    candidate = "adaptive" if x86 else "neon"
    highway = HIGHWAY_X86 if x86 else HIGHWAY
    if command("git", "-C", args.highway, "rev-parse", "HEAD").decode().strip() != highway:
        raise RuntimeError(f"expected Highway {highway}")
    if command("git", "-C", args.highway, "status", "--porcelain", "--untracked-files=no"):
        raise RuntimeError("Highway tracked sources must be clean")
    obj = root / "highway.o"
    binary = root / "compare"
    target = ("x86_64-linux-gnu", "-mcpu=x86_64_v3") if x86 else ("aarch64-macos", "-mcpu=baseline")
    flags = ("-OReleaseFast", "-target", *target)
    cxx = args.cxx or ("g++" if x86 else "clang++")
    cxx_target = ("-march=x86-64-v3", "-fcf-protection=none", "-DHWY_DISABLE_PCLMUL_AES") if x86 else ("-mcpu=apple-m1",)
    deps = ["--dep", "zev"]
    baseline = []
    baseline_rev = None
    if x86:
        before = root / "before"
        before.mkdir()
        baseline_rev = command("git", "rev-parse", "--verify", "--end-of-options", f"{args.zev_before}^{{commit}}", text=True).strip()
        subprocess.run(["tar", "-xf", "-", "-C", before], check=True,
                       input=command("git", "archive", baseline_rev, "src"))
        deps += ["--dep", "zev_before"]
        baseline = [*flags, f"-Mzev_before={before / 'src/root.zig'}"]
    builds = [
        [cxx, "-std=c++17", "-O3", "-DNDEBUG", "-DHWY_COMPILE_ONLY_STATIC", *cxx_target,
         "-I" + str(args.highway.resolve()), "-c", "bench/byte_filter/highway.cc", "-o", str(obj)],
        [args.zig, "build-exe", "-fllvm", "-lc", *flags, str(obj), *deps,
         "-Mroot=bench/byte_filter/main.zig", *flags, "-Mzev=src/root.zig", *baseline,
         f"-femit-bin={binary}", "--cache-dir", str(root / "cache")],
    ]
    started = time.monotonic()
    for argv in builds:
        command(*argv)
    build_seconds = time.monotonic() - started
    if x86:
        cpuinfo = Path("/proc/cpuinfo").read_text().splitlines()
        cpu = next(line.split(":", 1)[1].strip() for line in cpuinfo if line.startswith("model name"))
        text_bytes = next(int(line.split()[1]) for line in command("size", "-A", binary, text=True).splitlines()
                          if line.split()[:1] == [".text"])
        os.sched_setaffinity(0, {args.cpu})
    else:
        cpu = command("sysctl", "-n", "machdep.cpu.brand_string", text=True).strip()
        text_bytes = text_size(binary)
    sources = {}
    for version in (1, 2):
        path = f"src/lzfse/testdata/apple-zero-100k-v{version}.lzfse.hex"
        sources[path] = command("git", "-C", args.vort, "show", f"{VORT}:{path}")
    a, b = sources.values()
    rng = random.Random(0x5E7)
    mixed = bytes(rng.choice(b" \t\r\n" if rng.getrandbits(1) else b"0123456789abcdef") for _ in range(16384))
    cases = {
        **{f"prefix_{n}": (a[:n], n) for n in (1, 2, 3, 4, 5, 6, 7, 8, 9, 15, 16, 17, 31, 32, 33, 65)},
        **{f"short_mixed_{n}": (b"7 9\t1 f"[:n], n) for n in range(2, 8)},
        **{f"short_limited_{n}": (b"7 9\t1 f"[:n], 1) for n in range(2, 8)},
        **{f"short_dropped_{n}": (b" " * n, 0) for n in range(1, 8)},
        "short_late_zero": (b"      f", 0),
        "lzfse_v1": (a, len(a)), "lzfse_v2": (b, len(b)), "limited_v1": (a, 127),
        "exact_v1": (a, len(a.translate(None, b" \t\n\v\f\r"))),
        "replay_27k": (a * 16, len(a) * 16),
        "replay_13m": (a * 8192, len(a) * 8192),
        "half_kept": (mixed, len(mixed)), "none_kept": (b" " * 16384, 0),
        "all_kept": (b"0" * 16384, 16384),
        "all_128": (b"0" * 128, 128), "all_129": (b"0" * 129, 129),
        "none_with_capacity": (b" " * 16384, 16384),
        "mixed_after_prefix": (b"0" * 384 + mixed[:384], 768),
        "retained_prefix_exact_capacity": (b"0" * 128 + b" " * 149 + b"x", 128),
        "late_hit_zero_capacity": (b" " * 1023 + b"x", 0),
        "late_hit_with_capacity": (b" " * 997 + b"x" + mixed[:155], 128),
    }
    if args.short_capacities:
        for length in range(2, 8):
            cases[f"short_one_late_{length}"] = (b" " * (length - 1) + b"x", 1)
            cases[f"short_two_late_{length}"] = (b" " * (length - 2) + b"xY", 1)
            cases[f"short_two_apart_{length}"] = (b"x" + b" " * (length - 2) + b"Y", 1)
        for length in range(5, 8):
            cases[f"short_capacity_two_{length}"] = (b"xy zw t"[:length], 2)
    if args.batch_boundaries:
        for length in (127, 130, 135, 136, 143, 255, 256, 257, 511, 512, 513):
            cases[f"all_{length}"] = (b"0" * length, length)
        cases.update({
            "all_129_capacity_128": (b"0" * 129, 128),
            "all_135_capacity_129": (b"0" * 135, 129),
            "all_255_capacity_191": (b"0" * 255, 191),
            "drop_final_byte": (b"0" * 128 + b" ", 128),
            "drop_batch_tail_hit": (b" " * 128 + b"x", 129),
            "drop_batch_tail_hit_zero": (b" " * 128 + b"x", 0),
            "kept_then_dropped_batch": (b"0" * 128 + b" " * 128 + b"x", 257),
            "late_first_block": (b" " * 96 + b"x" + mixed[:160], 257),
        })
    if args.case:
        missing = set(args.case) - cases.keys()
        if missing:
            raise ValueError(f"unknown benchmark cases: {', '.join(sorted(missing))}")
        cases = {name: cases[name] for name in dict.fromkeys(args.case)}
    raw, results = [], {}
    for name, (data, capacity) in cases.items():
        text = root / "text"
        text.write_bytes(data)
        processes = []
        for process in range(args.processes):
            output = command(binary, text, str(capacity), str(args.rounds), *(("aa",) if args.aa else ()), text=True)
            rows = list(map(json.loads, output.splitlines()))
            if len(rows) != args.rounds * len(modes):
                raise RuntimeError("incomplete timings")
            samples = {mode: [] for mode in modes}
            for i, record in enumerate(rows):
                round_no, position = divmod(i, len(modes))
                mode = modes[(round_no // 2 + (position if round_no % 2 == 0 else len(modes) - 1 - position)) % len(modes)]
                if (record["round"], record["mode"]) != (round_no, mode) or record["ns"] <= 0:
                    raise RuntimeError("invalid sample order")
                samples[mode].append(record["ns"] / record["iterations"])
                raw.append(dict(record, case=name, process=process))
            report = {
                "median_ns": {mode: statistics.median(v) for mode, v in samples.items()},
                "p95_ns": {mode: percentile(v, .95) for mode, v in samples.items()},
                "speedup": {mode: paired(samples[mode], samples[candidate]) for mode in modes if mode != candidate},
            }
            if args.aa:
                report["aa"] = paired(samples["portable"], samples["portable_b"])
            processes.append(report)
        results[name] = {"input_sha256": sha(data), "bytes": len(data), "capacity": capacity,
                         "consumed": rows[-1]["consumed"], "written": rows[-1]["written"], "processes": processes}
        print(name, {mode: round(statistics.median(p["median_ns"][mode] for p in processes), 2) for mode in modes},
              flush=True)
    encoded = "".join(json.dumps(record) + "\n" for record in raw).encode()
    archive = gzip.compress(encoded, mtime=0)
    args.output.mkdir(parents=True, exist_ok=False)
    (args.output / "samples.ndjson.gz").write_bytes(archive)
    shutil.copy2(binary, args.output / "compare")
    (args.output / "summary.json").write_text(json.dumps({
        "schema": "zev.byte-filter/1", "host": platform.platform(),
        "cpu": cpu, "logical_cpu": args.cpu, "baseline": baseline_rev,
        "zig": command(args.zig, "version", text=True).strip(),
        "cxx": command(cxx, "--version", text=True).splitlines()[0],
        "vort": VORT, "highway": highway,
        "vort_inputs": {path: sha(data) for path, data in sources.items()},
        "source_sha256": {path: sha((repo / path).read_bytes()) for path in (
            "src/ops/compact_neon.zig", "src/ops/compact_x86.zig", "src/ops/compact_bytes.zig", "src/block.zig", "src/mask.zig", "src/algorithms.zig", "src/intrinsics/x86_avx2.zig", "tools/benchmark_byte_filter.py",
            "bench/byte_filter/main.zig", "bench/byte_filter/highway.cc")},
        "compilation_seconds": build_seconds, "builds": builds,
        "artifact_sha256": sha(binary.read_bytes()), "artifact_text_bytes": text_bytes,
        "rounds": args.rounds, "modes": modes, "raw_sha256": sha(encoded), "archive_sha256": sha(archive), "cases": results,
    }, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--vort", required=True, type=Path)
    parser.add_argument("--highway", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--processes", default=5, type=int)
    parser.add_argument("--rounds", type=int)
    parser.add_argument("--cpu", type=int)
    parser.add_argument("--cxx")
    parser.add_argument("--zev-before", default=ZEV_BEFORE)
    parser.add_argument("--aa", action="store_true", help="repeat the same Zev baseline as a separate timed label on x86")
    parser.add_argument("--short-capacities", action="store_true", help="also measure sparse and late matches with one or two output slots")
    parser.add_argument("--batch-boundaries", action="store_true", help="also measure tails and capacities around 128-byte batches")
    parser.add_argument("--case", action="append", help="measure only the named case (repeat for more cases)")
    args = parser.parse_args()
    host = (platform.system(), platform.machine())
    if host == ("Linux", "x86_64"):
        if args.cpu not in os.sched_getaffinity(0):
            parser.error("provide --cpu from the current affinity mask")
        cycle = 2 * (len(X86_MODES) + args.aa)
    elif host == ("Darwin", "arm64"):
        if args.aa:
            parser.error("--aa requires the x86 baseline module")
        cycle = 2 * len(MODES)
    else:
        parser.error("this comparison requires Linux x86_64 AVX2 or macOS arm64 NEON")
    if args.rounds is None:
        args.rounds = 2 * cycle
    if args.processes < 1 or args.rounds < cycle or args.rounds % cycle:
        parser.error(f"use at least one process and rounds in multiples of {cycle}")
    with tempfile.TemporaryDirectory(prefix="zev-byte-filter-") as directory:
        run(args, Path(directory).resolve(), Path(__file__).resolve().parents[1])


if __name__ == "__main__":
    main()
