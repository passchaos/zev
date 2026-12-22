#!/usr/bin/env python3
"""Measure JPEG RGB16 rows and public encoding with paired A/A and A/B runs."""
import argparse
import hashlib
from itertools import permutations
import json
import os
from pathlib import Path
import statistics
import subprocess

EXPERIMENT_DIR = Path(__file__).resolve().parent
WORKERS = {"previous_a": "previous", "previous_b": "previous", "current": "current"}
ORDERS = tuple(permutations(WORKERS))
ROW_PLAN = ((113, 400_000), (1919, 32_768), (4032, 16_384))
PHOTO_PLAN = (("cat", 320, 240), ("portrait_2", 113, 150))
SAMPLING = ("s444", "s422", "s420")


def sha256_file(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def fixture_hashes():
    hashes = {}
    for line in (EXPERIMENT_DIR / "fixtures.sha256").read_text().splitlines():
        expected, name = line.split(maxsplit=1)
        path = EXPERIMENT_DIR / name
        if sha256_file(path) != expected:
            raise ValueError(f"fixture SHA-256 changed for {path}")
        hashes[path.stem] = expected
    return hashes


def row_cases():
    for stage in ("luma", "ycbcr"):
        for width, iterations in ROW_PLAN:
            yield dict(kind="row", stage=stage, width=width, iterations=iterations)


def encode_cases(hashes):
    for photo, width, height in PHOTO_PLAN:
        for subsampling in SAMPLING:
            yield dict(
                kind="encode",
                photo=photo,
                fixture_sha256=hashes[photo],
                subsampling=subsampling,
                width=width,
                height=height,
            )


def run_worker(executable, encoded_dir, case, label):
    mode = WORKERS[label]
    kind = case["kind"]
    command = [str(executable), kind, mode]
    if kind == "row":
        expected = {key: case[key] for key in ("stage", "width", "iterations")}
        command += [expected["stage"], str(expected["width"]), str(expected["iterations"])]
    else:
        photo = case["photo"]
        subsampling = case["subsampling"]
        fixture = EXPERIMENT_DIR / "fixtures" / f"{photo}.jpg"
        artifact = encoded_dir / f"{photo}-{subsampling}-{label}.jpg"
        expected = dict(
            width=case["width"],
            height=case["height"],
            subsampling=subsampling,
            fixture=str(fixture),
        )
        command += [subsampling, str(fixture), str(artifact)]

    report = json.loads(subprocess.check_output(command, text=True))
    expected["mode"] = mode
    if any(report.get(key) != value for key, value in expected.items()):
        raise ValueError(f"unexpected {label} report for {case}: {report}")
    elapsed = report.get("elapsed_ns")
    if type(elapsed) is not int or elapsed <= 0:
        raise ValueError(f"invalid timing in {label} report: {report}")

    if kind == "row":
        digest = {"checksum": report["checksum"]}
    else:
        if report["previous_hits"] is not None or report["current_hits"] is not None:
            raise ValueError("the encode timing requires a ReleaseFast build with audit counters disabled")
        digest = {
            "output_bytes": artifact.stat().st_size,
            "sha256": sha256_file(artifact),
        }
        if digest["output_bytes"] <= 0 or any(report.get(key) != value for key, value in digest.items()):
            raise ValueError(f"JPEG bytes disagree with {label} report: {report}")

    return report, digest


def paired_stats(ratios):
    return {
        "pairs": len(ratios),
        "median_speedup": statistics.median(ratios),
        "geomean_speedup": statistics.geometric_mean(ratios),
        "min_speedup": min(ratios),
        "max_speedup": max(ratios),
    }


def measure_case(executable, encoded_dir, case, pairs, case_number, samples):
    expected_digest = None
    aa_ratios = []
    ab_ratios = []
    for pair in range(-2, pairs):
        order = ORDERS[(case_number + pair) % len(ORDERS)]
        reports = {}
        for label in order:
            report, digest = run_worker(executable, encoded_dir, case, label)
            if expected_digest is None:
                expected_digest = digest
            if digest != expected_digest:
                raise ValueError(f"{label} output changed for {case}: expected {expected_digest}, got {digest}")
            reports[label] = report

        samples.write(json.dumps({
            "case": case,
            "pair": pair,
            "warmup": pair < 0,
            "order": order,
            "reports": reports,
        }) + "\n")
        samples.flush()
        if pair >= 0:
            baseline_ns = reports["previous_a"]["elapsed_ns"]
            aa_ratios.append(baseline_ns / reports["previous_b"]["elapsed_ns"])
            ab_ratios.append(baseline_ns / reports["current"]["elapsed_ns"])

    return {
        **case,
        "output": expected_digest,
        "aa_previous_a_over_previous_b": paired_stats(aa_ratios),
        "ab_previous_a_over_current": paired_stats(ab_ratios),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path, required=True)
    parser.add_argument("--cpu", type=int, required=True)
    parser.add_argument("--pairs", type=int, default=12)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.pairs < 1:
        parser.error("--pairs must be positive")

    executable = args.exe.resolve(strict=True)
    with executable.open("rb") as source:
        if source.read(4) != b"\x7fELF":
            parser.error("--exe must point to the ELF used for all three labels")
    executable_sha256 = sha256_file(executable)
    hashes = fixture_hashes()
    output = args.output.resolve()
    output.mkdir()
    encoded_dir = output / "jpeg"
    encoded_dir.mkdir()
    (output / "executable.sha256").write_text(f"{executable_sha256}  {executable}\n")
    os.sched_setaffinity(0, {args.cpu})

    cases = [*row_cases(), *encode_cases(hashes)]
    summary = []
    with (output / "samples.jsonl").open("w") as samples:
        for case_number, case in enumerate(cases):
            result = measure_case(executable, encoded_dir, case, args.pairs, case_number, samples)
            print(json.dumps(result), flush=True)
            summary.append(result)

    if sha256_file(executable) != executable_sha256:
        raise ValueError("ELF SHA-256 changed during measurement")
    if fixture_hashes() != hashes:
        raise ValueError("fixture SHA-256 changed during measurement")

    (output / "summary.json").write_text(json.dumps({
        "executable": str(executable),
        "executable_sha256": executable_sha256,
        "cpu": args.cpu,
        "workers": WORKERS,
        "cases": summary,
    }, indent=2) + "\n")


if __name__ == "__main__":
    main()
