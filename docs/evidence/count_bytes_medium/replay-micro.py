#!/usr/bin/env python3
"""Verify medium count evidence entirely from a micro.tar.gz archive."""

import argparse
from dataclasses import dataclass
from functools import lru_cache
import gzip
from hashlib import sha256
import json
import math
from pathlib import Path, PurePosixPath
import random
import statistics
import struct
import tarfile


SCHEMA = "zev.count-medium-micro/1"
BASELINE = "8375a4e5987e190398b11bf9869181c8df00be33"
HIGHWAY = "cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66"
COMPILERS = ("gcc", "clang")
HOLDOUT = "medium-doc-holdout"
MODES = ("previous_a", "previous_b", "current", "highway_popcnt", "highway_sums8")
HIGHWAY_MODES = MODES[-2:]
PAIRS = (("previous_a", "previous_b"), ("previous_a", "current"),
         *((mode, "current") for mode in HIGHWAY_MODES))
MAGIC = b"zev.lines/1".ljust(16, b"\0")
CORPORA = ("training", "validation")
SUBSETS = {
    f"{name}-{kind}": (name, bounds)
    for kind, bounds in (("short", (0, 31)), ("medium", (129, 1023)))
    for name in CORPORA
}
LENGTHS = {
    *range(32), 32, 33, 63, 64, 65, 95, 96, 97,
    *(n + d for n in range(128, 1025, 32) for d in (-1, 0, 1)),
    *(n + d for n in (8064, 8192, 32640, 32768, 1048576) for d in (-1, 0, 1)),
}
CASES = (*CORPORA, *SUBSETS, *map(str, sorted(LENGTHS)))
OFFSETS = (0, 1, 38, 63)
OFFSET_CASES = tuple(
    "training validation training-medium validation-medium "
    "127 128 129 159 160 161 255 256 257 383 384 385 511 512 513 "
    "639 640 641 767 768 769 895 896 897 1023 1024".split()
)


@dataclass(frozen=True)
class Run:
    name: str
    compiler: str
    cpu: int | None
    offset: int | None
    rounds: int
    processes: int
    cases: tuple


def runs():
    for compiler in COMPILERS:
        yield Run(f"{compiler}-smoke", compiler, None, 63, 0, 1, CASES)
        for cpu, processes in ((6, 5), (8, 3)):
            yield Run(f"{compiler}-cpu{cpu}", compiler, cpu, None, 20, processes, CASES)
        for offset in OFFSETS:
            yield Run(f"{compiler}-offset{offset}", compiler, 6, offset, 20, 3, OFFSET_CASES)
        for cpu in (6, 8):
            yield Run(f"{compiler}-holdout{cpu}", compiler, cpu, None, 20, 5, (HOLDOUT,))


def sha(data):
    return sha256(data).hexdigest()


def same(actual, expected, context):
    if actual != expected:
        raise ValueError(f"{context} differs")


def item(record, keys):
    return tuple(record[key] for key in keys)


def safe_member(name):
    path = PurePosixPath(name)
    return path.parts and not path.is_absolute() and ".." not in path.parts and str(path) == name


def read_bundle(path):
    with tarfile.open(path, "r:gz") as archive:
        all_members = {}
        for entry in archive:
            if not entry.isfile() or not safe_member(entry.name) or entry.name in all_members:
                raise ValueError(f"unexpected archive member {entry.name}")
            with archive.extractfile(entry) as stream:
                all_members[entry.name] = stream.read()
    manifest = json.loads(all_members.pop("manifest.json"))
    same(manifest["schema"], SCHEMA, "archive schema")
    same(manifest["members_sha256"], {name: sha(data) for name, data in all_members.items()}, "archive members")
    same(manifest["runs"], [run.name for run in runs()], "archived run names")
    return all_members, manifest


def bank_rows(data):
    same(data[:16], MAGIC, "line-bank magic")
    count, = struct.unpack_from("<Q", data, 16)
    if not 1 <= count <= min(1_000_000, (len(data) - 24) // 8):
        raise ValueError("invalid line-bank count")
    rows = []
    cursor = 24
    for _ in range(count):
        size, = struct.unpack_from("<Q", data, cursor)
        cursor += 8
        end = cursor + size
        if end > len(data):
            raise ValueError("truncated line-bank record")
        rows.append(data[cursor:end])
        cursor = end
    same(cursor, len(data), "line-bank size")
    return rows


def encode_rows(rows):
    return MAGIC + struct.pack("<Q", len(rows)) + b"".join(
        struct.pack("<Q", len(row)) + row for row in rows
    )


def case_inputs(files):
    def describe(data, rows):
        starts = sum(sum(byte < 0x80 or byte >= 0xc0 for byte in row) for row in rows)
        return sha(data), len(rows), sum(map(len, rows)), starts

    cases = {}
    banks = {}
    for name in (*CORPORA, HOLDOUT):
        data = files[f"inputs/{name}.bank"]
        rows = bank_rows(data)
        info = json.loads(files[f"inputs/{name}.json"])
        expected = describe(data, rows)
        same(item(info, ("sha256", "calls", "bytes", "expected_starts")), expected, f"{name} input manifest")
        banks[name] = rows
        cases[name] = (expected, None)
    if any(not 129 <= len(row) <= 1023 for row in banks[HOLDOUT]):
        raise ValueError("holdout contains an out-of-range row")
    holdout_bodies = {row.rstrip(b"\r\n") for row in banks[HOLDOUT]}
    for name in CORPORA:
        if holdout_bodies.intersection(row.rstrip(b"\r\n") for row in banks[name]):
            raise ValueError(f"holdout overlaps {name}")
    for case, (name, (lo, hi)) in SUBSETS.items():
        rows = [row for row in banks[name] if lo <= len(row) <= hi]
        data = encode_rows(rows)
        cases[case] = (describe(data, rows), {
            "bank": f"docs/evidence/count_corpus/{name}.bank",
            "sha256": cases[name][0][0],
            "manifest_commit": "f853a7d0a5184d73edee4bba25a325fa7949f00b",
            "row_length_bytes": [lo, hi],
        })
    pattern = bytes((i * 73 + 11) & 0xff for i in range(256))
    for n in sorted(LENGTHS):
        rows = [(pattern * ((n + 255) // 256))[:n]]
        cases[str(n)] = (describe(encode_rows(rows), rows), None)
    return cases


def check_builds(files, manifest):
    source_files = {
        name.removeprefix("sources/"): sha(data)
        for name, data in sorted(files.items()) if name.startswith("sources/")
    }
    source_index = "".join(f"{digest}  {name}\n" for name, digest in source_files.items()).encode()
    same(files["source-sha256.txt"], source_index, "rerun source index")
    selected = files["provenance/selected-sha256.txt"].decode("ascii").split()
    same(selected, [source_files["src/ops/count_x86.zig"], "src/ops/count_x86.zig"], "selected kernel")
    builds = {}
    for compiler in COMPILERS:
        build = json.loads(files[f"builds/{compiler}.json"])
        same(build["previous_commit"], BASELINE, f"{compiler} baseline")
        same(build["highway_commit"], HIGHWAY, f"{compiler} Highway revision")
        if not build["commands"] or not build["source_sha256"]:
            raise ValueError(f"missing build provenance for {compiler}")
        cxx = {"gcc": "g++", "clang": "clang++-21"}[compiler]
        same(Path(build["commands"][0][0]).name, cxx, f"{compiler} C++ command")
        if "-march=x86-64-v3" not in build["commands"][0] or "-mcpu=x86_64_v3" not in build["commands"][1]:
            raise ValueError(f"{compiler} build does not attest the v3 target")
        for path, digest in build["source_sha256"].items():
            if not safe_member(path):
                raise ValueError(f"invalid source path {path}")
            same(sha(files[f"sources/{path}"]), digest, f"{compiler} source {path}")
        builds[compiler] = build
    same(builds["gcc"]["source_sha256"], builds["clang"]["source_sha256"], "GCC/Clang sources")
    same(builds["gcc"]["zev_head"], builds["clang"]["zev_head"], "GCC/Clang source revision")
    same(manifest["executable_sha256"], {name: build["executable_sha256"] for name, build in builds.items()},
         "archived ELF digests")
    return builds


def check_summary(spec, summary, build):
    same(summary["schema"], "zev.count-bytes/1", f"{spec.name} schema")
    same(tuple(summary["modes"]), MODES, f"{spec.name} modes")
    same(item(summary, ("logical_cpu", "input_offset", "rounds", "processes")),
         (spec.cpu, spec.offset, spec.rounds, spec.processes), f"{spec.name} execution matrix")
    same(tuple(case["name"] for case in summary["cases"]), spec.cases, f"{spec.name} ordered shapes")
    same(summary["build"], build, f"{spec.name} build provenance")
    same(summary["executable_sha256"], build["executable_sha256"], f"{spec.name} ELF digest")


def raw_samples(summary, compressed, context):
    raw = gzip.decompress(compressed)
    same(item(summary["archive"], ("file", "archive_sha256", "raw_sha256")),
         ("samples.ndjson.gz", sha(compressed), sha(raw)), f"{context} raw and compressed digests")
    return raw


@lru_cache(maxsize=None)
def bootstrap_indices(length):
    rng = random.Random(0x5E7)
    return [rng.choices(range(length), k=length) for _ in range(2000)]


def paired(reference, candidate):
    ratios = [a / b for a, b in zip(reference, candidate)]
    bootstrap = sorted(statistics.median(ratios[i] for i in indices) for indices in bootstrap_indices(len(ratios)))

    def percentile(fraction):
        position = (len(bootstrap) - 1) * fraction
        low, high = math.floor(position), math.ceil(position)
        return bootstrap[low] + (bootstrap[high] - bootstrap[low]) * (position - low)

    return {
        "median_speedup": statistics.median(ratios),
        "ci95": [percentile(.025), percentile(.975)],
        "pairs": len(ratios), "bootstrap_resamples": len(bootstrap),
    }


def statistics_for(timings, fastest):
    pairs = {f"{a}/{b}": paired(timings[a], timings[b]) for a, b in PAIRS}
    pairs["fastest_highway/current"] = pairs[f"{fastest}/current"]
    return {
        "median_ns_per_call": {mode: statistics.median(timings[mode]) for mode in MODES},
        "paired": pairs,
    }


def verify_run(spec, summary, raw, inputs):
    records = iter(map(json.loads, raw.splitlines()))
    sample_count = metadata_count = 0
    for case in summary["cases"]:
        name = case["name"]
        where = f"{spec.name}/{name}"
        (digest, calls, size, expected), source = inputs[name]
        same(item(case, ("input_sha256", "calls", "bytes", "expected")), (digest, calls, size, expected), where + " input")
        same(case.get("source"), source, where + " subset provenance")
        iterations = max(1, min((16 << 20) // max(1, size), (1 << 18) // calls)) if spec.rounds else 1
        same(case["iterations"], iterations, where + " iterations")
        same(item(case, ("current_lanes", "previous_lanes")), (32, 32), where + " vector widths")
        offsets = case["first_line_offsets"]
        same(len(offsets), spec.processes, where + " offset count")
        timings_by_process = []
        for process, offset in enumerate(offsets):
            metadata = next(records)
            metadata_count += 1
            if type(offset) is not int or not 0 <= offset < 64:
                raise ValueError(where + " invalid first-line offset")
            if spec.offset is not None:
                same(offset, spec.offset, where + " requested offset")
            same(metadata, {
                "type": "metadata", "case": name, "process": process,
                "rounds": spec.rounds, "iterations": iterations,
                "current_lanes": 32, "previous_lanes": 32,
                "calls": calls, "bytes": size, "expected": expected,
                "first_line_offset": offset,
            }, where + " worker metadata")
            times = {mode: [] for mode in MODES}
            for round_no in range(spec.rounds):
                for position in range(len(MODES)):
                    order = position if round_no % 2 == 0 else len(MODES) - 1 - position
                    mode = MODES[(round_no // 2 + order) % len(MODES)]
                    record = next(records)
                    same(item(record, ("type", "case", "process", "round", "position", "mode", "iterations", "result")),
                         ("sample", name, process, round_no, position, mode, iterations, expected * iterations),
                         where + " sample sequence or count")
                    if type(record["ns"]) is not int or record["ns"] <= 0:
                        raise ValueError(where + " invalid duration")
                    times[mode].append(record["ns"] / (iterations * calls))
                    sample_count += 1
            timings_by_process.append(times)
        if not spec.rounds:
            if any(key in case for key in ("paired", "median_ns_per_call", "processes", "fastest_highway")):
                raise ValueError(where + " smoke run contains timing fields")
            continue
        fastest = min(HIGHWAY_MODES, key=lambda mode: statistics.median(
            statistics.median(times[mode]) for times in timings_by_process
        ))
        same(case["fastest_highway"], fastest, where + " Highway selection")
        same(case["processes"], [
            dict(statistics_for(times, fastest), process=process, first_line_offset=offsets[process])
            for process, times in enumerate(timings_by_process)
        ], where + " per-process statistics")
        merged = {mode: [value for times in timings_by_process for value in times[mode]] for mode in MODES}
        same({key: case[key] for key in ("median_ns_per_call", "paired")}, statistics_for(merged, fastest),
             where + " pooled statistics")
    if next(records, None) is not None:
        raise ValueError(f"{spec.name} has extra raw records")
    return sample_count, metadata_count


def project_summary(summary):
    return {
        case["name"]: {
            "aa": case["paired"]["previous_a/previous_b"],
            "ab": case["paired"]["previous_a/current"],
            "highway": case["paired"]["fastest_highway/current"],
            "fastest_highway": case["fastest_highway"],
            "median_ns_per_call": case["median_ns_per_call"],
        }
        for case in summary["cases"] if summary["rounds"]
    }


def verify_bundle(files, manifest):
    builds = check_builds(files, manifest)
    inputs = case_inputs(files)
    results = {}
    samples = metadata_count = 0
    for spec in runs():
        prefix = f"runs/{spec.name}/"
        summary = json.loads(files[prefix + "summary.json"])
        check_summary(spec, summary, builds[spec.compiler])
        raw = raw_samples(summary, files[prefix + "samples.ndjson.gz"], spec.name)
        try:
            count, metadata = verify_run(spec, summary, raw, inputs)
        except StopIteration as exc:
            raise ValueError(f"{spec.name} has missing raw records") from exc
        samples += count
        metadata_count += metadata
        if spec.rounds:
            results[spec.name] = project_summary(summary)
        print(f"{spec.name}: {len(spec.cases)} cases, {count} timings, {metadata} metadata rows", flush=True)
    same({"samples": samples, "metadata_rows": metadata_count}, manifest["counts"], "archive totals")
    same(results, json.loads(files["results.json"]), "compact results")
    print(f"Verified {samples} timings and {metadata_count} metadata rows across {len(tuple(runs()))} runs.")


def main():
    parser = argparse.ArgumentParser(
        description=__doc__,
        epilog="For a new run, print the recipe with --print-rerun, then invoke it with "
        "the archive, Zev Git repo, Highway Git repo and a new output directory.",
    )
    parser.add_argument("archive", type=Path)
    parser.add_argument("--print-rerun", action="store_true", help="print the archived build and measurement recipe")
    args = parser.parse_args()
    files, manifest = read_bundle(args.archive)
    if args.print_rerun:
        print(files["rerun.sh"].decode("utf-8"), end="")
    else:
        verify_bundle(files, manifest)


if __name__ == "__main__":
    main()
