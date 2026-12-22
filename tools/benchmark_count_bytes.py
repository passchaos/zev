"""Measure real Zev countIf and Highway byte counting in one x86-64-v3 ELF."""
import argparse
import json
import os
from pathlib import Path
import platform
import statistics
import struct
import subprocess
import tempfile

from benchmark_minmax import previous_source, sha
from comparison.archive import write as write_samples
from comparison.corpus import MAGIC
from comparison.stats import paired


REPO = Path(__file__).resolve().parents[1]
PREVIOUS = "f853a7d0a5184d73edee4bba25a325fa7949f00b"
HIGHWAY = "cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66"
HIGHWAY_MODES = ("highway_popcnt", "highway_sums8")
MODES = ("previous_a", "previous_b", "current", *HIGHWAY_MODES)
CORPORA = ("training", "validation")
LENGTHS = (
    0, 1, 2, 3, 4, 7, 8, 15, 16, 17, 31, 32, 33, 63, 64, 65,
    127, 128, 129, 255, 256, 257,
    *(size + offset for size in (512, 1024, 8064, 8 << 10, 32640, 32 << 10, 1 << 20) for offset in (-1, 0, 1)),
)
CASES = (*CORPORA, *map(str, LENGTHS))


def run(*argv):
    return subprocess.check_output(argv, cwd=REPO, text=True, timeout=120)


def build(args, directory):
    if run("git", "-C", args.highway, "rev-parse", "HEAD").strip() != HIGHWAY or run(
        "git", "-C", args.highway, "status", "--porcelain", "--untracked-files=no"
    ):
        raise ValueError(f"use a clean Highway {HIGHWAY} checkout")
    revision, previous = previous_source(REPO, directory, PREVIOUS)
    obj = directory / "highway.o"
    exe = args.output / "count-bytes"
    flags = ["-OReleaseFast", "-target", "x86_64-linux-gnu", "-mcpu=x86_64_v3"]
    commands = [
        [args.cxx, "-std=c++17", "-O3", "-DNDEBUG", "-march=x86-64-v3", "-fcf-protection=none",
         "-DHWY_DISABLE_PCLMUL_AES", "-DHWY_COMPILE_ONLY_STATIC", "-I", args.highway,
         "-c", "bench/count_bytes/highway.cc", "-o", obj],
        [args.zig, "build-exe", "-fllvm", "-lc", obj, *flags,
         "--dep", "zev", "--dep", "zev_previous", "--dep", "line_bank",
         "-Mroot=bench/count_bytes/main.zig", *flags, "-Mzev=src/root.zig",
         *flags, f"-Mzev_previous={previous}", *flags, "-Mline_bank=bench/comparison/line_bank.zig",
         f"-femit-bin={exe}", "--cache-dir", directory / "cache"],
    ]
    for command in commands:
        run(*command)
    sources = (
        "bench/count_bytes/main.zig", "bench/count_bytes/kernels.zig", "bench/count_bytes/highway.cc",
        "bench/comparison/line_bank.zig", "src/root.zig", "src/algorithms.zig",
        "src/block.zig", "src/mask.zig", "src/ops/count_x86.zig", "src/ops/compact_x86.zig",
        "tools/benchmark_count_bytes.py", "tools/benchmark_minmax.py",
        "tools/comparison/archive.py", "tools/comparison/corpus.py", "tools/comparison/stats.py",
    )
    info = {
        "executable_sha256": sha(exe), "previous_commit": revision, "highway_commit": HIGHWAY,
        "zev_head": run("git", "rev-parse", "HEAD").strip(),
        "zig": run(args.zig, "version").strip(), "cxx": run(args.cxx, "--version").splitlines()[0],
        "commands": [[str(arg) for arg in command] for command in commands],
        "source_sha256": {source: sha(REPO / source) for source in sources if (REPO / source).is_file()},
    }
    (args.output / "build.json").write_text(json.dumps(info, indent=2) + "\n")
    return exe, info


def case_input(name, directory):
    manifest = None
    if name in CORPORA:
        relative = f"docs/evidence/count_corpus/{name}.json"
        manifest = json.loads(run("git", "show", f"{PREVIOUS}:{relative}"))
        path = REPO / Path(relative).with_suffix(".bank")
        data = path.read_bytes()
    else:
        length = int(name)
        path = directory / f"{name}.bank"
        pattern = bytes((i * 73 + 11) & 0xff for i in range(256))
        row = (pattern * ((length + 255) // 256))[:length]
        data = MAGIC + struct.pack("<QQ", 1, length) + row
        path.write_bytes(data)

    if data[:16] != MAGIC:
        raise ValueError(f"invalid line-bank header in {name}")
    calls, = struct.unpack_from("<Q", data, 16)
    offset, total_bytes, expected = 24, 0, 0
    for _ in range(calls):
        length, = struct.unpack_from("<Q", data, offset)
        offset += 8
        row = data[offset:offset + length]
        total_bytes += length
        expected += sum((byte & 0xc0) != 0x80 for byte in row)
        offset += length
    if calls == 0 or offset != len(data):
        raise ValueError(f"invalid line-bank length in {name}")
    digest = sha(path)
    if manifest and (digest, calls, total_bytes, expected) != (
        manifest["sha256"], manifest["calls"], manifest["bytes"], manifest["expected_starts"]
    ):
        raise ValueError(f"frozen corpus or scalar result drift in {name}")
    return path, {"calls": calls, "bytes": total_bytes, "expected": expected, "input_sha256": digest}


def timing_stats(timings):
    pairs = (("previous_a", "previous_b"), ("previous_a", "current"),
             *((mode, "current") for mode in HIGHWAY_MODES))
    return {
        "median_ns_per_call": {mode: statistics.median(times) for mode, times in timings.items()},
        "paired": {f"{reference}/{candidate}": paired(timings[reference], timings[candidate])
                   for reference, candidate in pairs},
    }


def measure(args, exe, directory, name, raw):
    path, case = case_input(name, directory)
    calls, total_bytes, expected = (case[key] for key in ("calls", "bytes", "expected"))
    rounds = 0 if args.smoke else args.rounds
    iterations = 1 if args.smoke else max(1, min((16 << 20) // max(1, total_bytes), (1 << 18) // calls))
    process_count = 1 if args.smoke else args.processes
    command = [exe, path, str(rounds), str(iterations)]
    if args.input_offset is not None:
        command.append(str(args.input_offset))
    timings = {mode: [] for mode in MODES}
    processes = []
    first_line_offsets = []
    for process in range(process_count):
        process_times = {mode: [] for mode in MODES}
        metadata, *samples = map(json.loads, run(*command).splitlines())
        expected_metadata = {
            "type": "metadata", "calls": calls, "bytes": total_bytes,
            "expected": expected, "rounds": rounds, "iterations": iterations,
        }
        if any(metadata[key] != value for key, value in expected_metadata.items()):
            raise ValueError(f"scalar reference or workload disagreement in {name}: {metadata}")
        first_line_offset = metadata["first_line_offset"]
        if type(first_line_offset) is not int or not 0 <= first_line_offset < 64:
            raise ValueError(f"invalid first-line offset in {name}: {first_line_offset}")
        if args.input_offset is not None and first_line_offset != args.input_offset:
            raise ValueError(f"first-line offset in {name}: expected {args.input_offset}, got {first_line_offset}")
        first_line_offsets.append(first_line_offset)
        if len(samples) != rounds * len(MODES):
            raise ValueError(f"incomplete run in {name}")
        raw.append(dict(metadata, case=name, process=process))
        for index, record in enumerate(samples):
            round_no, position = divmod(index, len(MODES))
            order = position if round_no % 2 == 0 else len(MODES) - 1 - position
            mode = MODES[(round_no // 2 + order) % len(MODES)]
            if (record["type"], record["round"], record["position"], record["mode"]) != (
                "sample", round_no, position, mode
            ):
                raise ValueError(f"invalid sample order in {name}")
            if record["iterations"] != iterations or record["result"] != expected * iterations or record["ns"] <= 0:
                raise ValueError(f"invalid elapsed time or count in {name}: {record}")
            process_times[mode].append(record["ns"] / (iterations * calls))
            raw.append(dict(record, case=name, process=process))
        if rounds:
            for mode, times in process_times.items():
                timings[mode].extend(times)
            processes.append(dict(timing_stats(process_times), process=process, first_line_offset=first_line_offset))

    case.update(name=name, iterations=iterations, current_lanes=metadata["current_lanes"],
                previous_lanes=metadata["previous_lanes"], first_line_offsets=first_line_offsets)
    if rounds:
        highway_medians = {
            mode: statistics.median(process["median_ns_per_call"][mode] for process in processes)
            for mode in HIGHWAY_MODES
        }
        fastest = min(highway_medians, key=highway_medians.__getitem__)
        case.update(timing_stats(timings), processes=processes, fastest_highway=fastest)
        for report in (case, *processes):
            report["paired"]["fastest_highway/current"] = report["paired"][f"{fastest}/current"]
    print(name, case.get("median_ns_per_call", expected), flush=True)
    return case


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--exe", type=Path, help="rerun with an existing ELF")
    source.add_argument("--build-only", action="store_true")
    parser.add_argument("--smoke", action="store_true", help="verify every selected row without timing")
    parser.add_argument("--highway", type=Path, default=Path.home() / "Work/highway")
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--cxx", default="g++")
    parser.add_argument("--cpu", type=int, help="logical CPU for all timed workers")
    parser.add_argument("--rounds", type=int, default=10)
    parser.add_argument("--processes", type=int, default=3)
    parser.add_argument("--case", action="append", choices=CASES)
    parser.add_argument("--input-offset", type=int, metavar="0..63", help="address of the first row modulo 64")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.input_offset is not None and not 0 <= args.input_offset < 64:
        parser.error("--input-offset must be between 0 and 63")
    if args.processes < 1:
        parser.error("--processes must be positive")
    if not (args.build_only or args.smoke):
        if args.rounds < 10 or args.rounds % 10:
            parser.error("timing requires --rounds to be a positive multiple of 10")
        if args.cpu is None:
            parser.error("--cpu is required for timing")
    if args.cpu is not None and args.cpu not in os.sched_getaffinity(0):
        parser.error("--cpu must be in the available CPU set")
    args.highway = args.highway.resolve()
    args.output = args.output.resolve()
    args.output.mkdir(parents=True)
    with tempfile.TemporaryDirectory(prefix="zev-count-bytes-") as temporary:
        directory = Path(temporary)
        if args.exe:
            exe = args.exe.resolve()
            with exe.open("rb") as handle:
                if handle.read(4) != b"\x7fELF":
                    parser.error("--exe must point to an ELF")
            provenance = exe.with_name("build.json")
            info = json.loads(provenance.read_text()) if provenance.is_file() else {}
            if info.get("executable_sha256", sha(exe)) != sha(exe):
                raise ValueError("ELF SHA-256 does not match build.json")
        else:
            exe, info = build(args, directory)
        if args.build_only:
            return
        fingerprint = sha(exe)
        if args.cpu is not None:
            os.sched_setaffinity(0, {args.cpu})
        raw = []
        cases = [measure(args, exe, directory, name, raw) for name in dict.fromkeys(args.case or CASES)]
        if sha(exe) != fingerprint:
            raise ValueError("ELF changed during measurement")
        archive = write_samples(args.output / "samples.ndjson.gz", "".join(json.dumps(row) + "\n" for row in raw))
        report = {
            "schema": "zev.count-bytes/1", "host": platform.platform(), "logical_cpu": args.cpu,
            "executable": str(exe), "executable_sha256": fingerprint, "build": info,
            "input_offset": args.input_offset,
            "rounds": 0 if args.smoke else args.rounds, "processes": 1 if args.smoke else args.processes,
            "modes": MODES, "archive": archive, "cases": cases,
            "fastest_highway_selection": "lowest median of process medians for each case",
        }
        (args.output / "summary.json").write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
