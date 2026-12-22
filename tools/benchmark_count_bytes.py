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
CORPUS_REF = "f853a7d0a5184d73edee4bba25a325fa7949f00b"
DEFAULT_BASELINE_REF = CORPUS_REF
HIGHWAY = "cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66"
HIGHWAY_MODES = ("highway_popcnt", "highway_sums8")
MODES = ("previous_a", "previous_b", "current", *HIGHWAY_MODES)
CORPORA = ("training", "validation")
CORPUS_SUBSETS = {
    f"{name}-{kind}": (name, bounds)
    for kind, bounds in (("short", (0, 31)), ("medium", (129, 1023)))
    for name in CORPORA
}
LENGTHS = (
    0, 1, 2, 3, 4, 7, 8, 15, 16, 17, 31, 32, 33, 63, 64, 65,
    127, 128, 129, 255, 256, 257,
    *(size + offset for size in (512, 1024, 8064, 8 << 10, 32640, 32 << 10, 1 << 20) for offset in (-1, 0, 1)),
)
DEFAULT_CASES = (*CORPORA, *map(str, LENGTHS))
GROUP_BOUNDARIES = (
    95, 96, 97,
    *(size + offset for size in range(128, 1025, 32) for offset in (-1, 0, 1)),
)
CASES = (*CORPORA, *CORPUS_SUBSETS, *map(str, sorted({*LENGTHS, *range(32), *GROUP_BOUNDARIES})))


def case_name(value):
    if value in CASES:
        return value
    # readFileAlloc rejects a bank that reaches its 8 MiB limit, including both u64 fields.
    max_length = (8 << 20) - 1 - len(MAGIC) - 2 * struct.calcsize("<Q")
    if value.isascii() and value.isdecimal():
        digits = value.lstrip("0") or "0"
        if len(digits) <= len(str(max_length)) and int(digits) <= max_length:
            return digits
    raise argparse.ArgumentTypeError(
        f"expected a corpus name or a byte length between 0 and {max_length}"
    )


def run(*argv):
    return subprocess.check_output(argv, cwd=REPO, text=True, timeout=120)


def build(args, directory):
    if run("git", "-C", args.highway, "rev-parse", "HEAD").strip() != HIGHWAY or run(
        "git", "-C", args.highway, "status", "--porcelain", "--untracked-files=no"
    ):
        raise ValueError(f"use a clean Highway {HIGHWAY} checkout")
    baseline_ref = args.baseline_ref if args.baseline_ref is not None else DEFAULT_BASELINE_REF
    revision, previous = previous_source(REPO, directory, baseline_ref)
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
        "executable_sha256": sha(exe), "baseline_ref": baseline_ref,
        "previous_commit": revision, "highway_commit": HIGHWAY,
        "zev_head": run("git", "rev-parse", "HEAD").strip(),
        "zig": run(args.zig, "version").strip(), "cxx": run(args.cxx, "--version").splitlines()[0],
        "commands": [[str(arg) for arg in command] for command in commands],
        "source_sha256": {source: sha(REPO / source) for source in sources if (REPO / source).is_file()},
    }
    (args.output / "build.json").write_text(json.dumps(info, indent=2) + "\n")
    return exe, info


def bank_rows(data, path):
    if len(data) < 24 or data[:16] != MAGIC:
        raise ValueError(f"invalid line-bank header in {path}")
    calls, = struct.unpack_from("<Q", data, 16)
    rows, offset = [], 24
    for _ in range(calls):
        if len(data) - offset < 8:
            raise ValueError(f"truncated line length in {path}")
        length, = struct.unpack_from("<Q", data, offset)
        offset += 8
        if length > len(data) - offset:
            raise ValueError(f"truncated line payload in {path}")
        rows.append(data[offset:offset + length])
        offset += length
    if not rows or offset != len(data):
        raise ValueError(f"invalid line-bank length in {path}")
    return rows


def describe_bank(path, rows):
    return {
        "calls": len(rows),
        "bytes": sum(map(len, rows)),
        "expected": sum((byte & 0xc0) != 0x80 for row in rows for byte in row),
        "input_sha256": sha(path),
    }


def write_bank(path, rows):
    if not rows:
        raise ValueError(f"no rows selected for {path}")
    path.write_bytes(MAGIC + struct.pack("<Q", len(rows)) +
                     b"".join(struct.pack("<Q", len(row)) + row for row in rows))
    return path, describe_bank(path, rows)


def case_input(name, directory):
    corpus, bounds = CORPUS_SUBSETS.get(name, (name, None))
    if corpus not in CORPORA:
        length = int(name)
        pattern = bytes((i * 73 + 11) & 0xff for i in range(256))
        row = (pattern * ((length + 255) // 256))[:length]
        return write_bank(directory / f"{name}.bank", [row])

    relative = Path(f"docs/evidence/count_corpus/{corpus}.bank")
    path = REPO / relative
    manifest = json.loads(run("git", "show", f"{CORPUS_REF}:{relative.with_suffix('.json')}"))
    rows = bank_rows(path.read_bytes(), path)
    source = describe_bank(path, rows)
    keys = ("input_sha256", "calls", "bytes", "expected")
    manifest_keys = ("sha256", "calls", "bytes", "expected_starts")
    if tuple(source[key] for key in keys) != tuple(manifest[key] for key in manifest_keys):
        raise ValueError(f"frozen corpus or scalar result drift in {corpus}")
    if bounds is None:
        return path, source

    lower, upper = bounds
    selected = [row for row in rows if lower <= len(row) <= upper]
    path, report = write_bank(directory / f"{name}.bank", selected)
    report["source"] = {
        "bank": str(relative), "sha256": source["input_sha256"], "manifest_commit": CORPUS_REF,
        "row_length_bytes": [lower, upper],
    }
    return path, report


def timing_stats(timings):
    pairs = (("previous_a", "previous_b"), ("previous_a", "current"),
             *((mode, "current") for mode in HIGHWAY_MODES))
    return {
        "median_ns_per_call": {mode: statistics.median(times) for mode, times in timings.items()},
        "paired": {f"{reference}/{candidate}": paired(timings[reference], timings[candidate])
                   for reference, candidate in pairs},
    }


def measure(args, exe, name, path, case, raw):
    calls, total_bytes, expected = (case[key] for key in ("calls", "bytes", "expected"))
    rounds = 0 if args.smoke else args.rounds
    iterations = 1 if args.smoke else max(1, min((16 << 20) // max(1, total_bytes), (1 << 18) // calls))
    process_count = 1 if args.smoke else args.processes
    command = [exe, path, str(rounds), str(iterations)]
    input_offset = args.row_offset if args.row_offset is not None else args.input_offset
    if args.row_offset is not None:
        command += ["--row-offset", str(args.row_offset)]
    elif args.input_offset is not None:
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
        if input_offset is not None and first_line_offset != input_offset:
            raise ValueError(f"first-line offset in {name}: expected {input_offset}, got {first_line_offset}")
        if args.row_offset is not None:
            row_offset = metadata.get("row_offset")
            verified = metadata.get("rows_offset_verified")
            if type(row_offset) is not int or row_offset != args.row_offset or type(verified) is not int or verified != calls:
                raise ValueError(f"row offset verification differs in {name}: {metadata}")
        elif "row_offset" in metadata or "rows_offset_verified" in metadata:
            raise ValueError(f"unexpected row offset verification in {name}: {metadata}")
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
    parser.add_argument("--baseline-ref", help=f"Zev baseline Git ref (build default {DEFAULT_BASELINE_REF})")
    parser.add_argument("--smoke", action="store_true", help="verify every selected row without timing")
    parser.add_argument("--highway", type=Path, default=Path.home() / "Work/highway")
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--cxx", default="g++")
    parser.add_argument("--cpu", type=int, help="logical CPU for all timed workers")
    parser.add_argument("--rounds", type=int, default=10)
    parser.add_argument("--processes", type=int, default=3)
    inputs = parser.add_mutually_exclusive_group()
    inputs.add_argument("--case", action="append", type=case_name, metavar="NAME_OR_BYTES",
                        help="frozen corpus name or synthetic byte length (repeatable)")
    inputs.add_argument("--bank", type=Path, help="measure a supplied zev.lines/1 bank in its original row order")
    layout = parser.add_mutually_exclusive_group()
    layout.add_argument("--input-offset", type=int, metavar="0..63", help="address of the first row modulo 64")
    layout.add_argument("--row-offset", type=int, metavar="0..63", help="place every row at this offset modulo 64")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.input_offset is not None and not 0 <= args.input_offset < 64:
        parser.error("--input-offset must be between 0 and 63")
    if args.row_offset is not None and not 0 <= args.row_offset < 64:
        parser.error("--row-offset must be between 0 and 63")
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
            if args.baseline_ref is not None:
                revision = run("git", "rev-parse", "--verify", "--end-of-options",
                               args.baseline_ref + "^{commit}").strip()
                if info.get("previous_commit") != revision:
                    raise ValueError(f"build.json does not attest baseline {revision}")
        else:
            exe, info = build(args, directory)
        if args.build_only:
            return
        fingerprint = sha(exe)
        if args.cpu is not None:
            os.sched_setaffinity(0, {args.cpu})
        raw = []
        if args.bank:
            bank = args.bank.resolve()
            case = describe_bank(bank, bank_rows(bank.read_bytes(), bank))
            cases = [measure(args, exe, bank.stem, bank, case, raw)]
        else:
            cases = [measure(args, exe, name, *case_input(name, directory), raw)
                     for name in dict.fromkeys(args.case or DEFAULT_CASES)]
        if sha(exe) != fingerprint:
            raise ValueError("ELF changed during measurement")
        archive = write_samples(args.output / "samples.ndjson.gz", "".join(json.dumps(row) + "\n" for row in raw))
        report = {
            "schema": "zev.count-bytes/1", "host": platform.platform(), "logical_cpu": args.cpu,
            "executable": str(exe), "executable_sha256": fingerprint, "build": info,
            "input_offset": args.row_offset if args.row_offset is not None else args.input_offset,
            "rounds": 0 if args.smoke else args.rounds, "processes": 1 if args.smoke else args.processes,
            "modes": MODES, "archive": archive, "cases": cases,
            "fastest_highway_selection": "lowest median of process medians for each case",
        }
        if args.row_offset is not None:
            report["row_offset"] = args.row_offset
        (args.output / "summary.json").write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
