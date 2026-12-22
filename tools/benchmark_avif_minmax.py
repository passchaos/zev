"""Compare scalar and Zev extrema in the same isolated AVIF decoder binary."""

import argparse
import hashlib
import json
import math
from pathlib import Path
import statistics
import subprocess

from comparison.archive import write
from comparison.stats import paired


EVIDENCE = Path(__file__).resolve().parents[1] / "docs/evidence/integer_extrema"
ENV = {"PATH": "/usr/bin:/bin", "LC_ALL": "C", "TZ": "UTC"}
TIMING_FIELDS = {"samples_ns", "process_peak_rss_bytes", "iterations"}
AUDIT_FIELDS = {"into_extrema", "owned_extrema", "into_vector_blocks", "owned_vector_blocks"}
ALLOCATION_FIELDS = {"allocations", "requested_bytes", "peak_live_bytes"}


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def signature(report, ignored=()):
    return {key: value for key, value in report.items()
            if key not in TIMING_FIELDS | {"extrema_mode"} and key not in ignored}


def run(worker, path, case, iterations, cpu, mode):
    argv = ["taskset", "-c", str(cpu), str(worker), str(path), str(iterations), mode]
    report = json.loads(subprocess.check_output(argv, text=True, env=ENV, timeout=60))
    if (report["source_sha256"], report["output_sha256"], report["iterations"],
            report["cpu"], report["extrema_mode"]) != (case["sha256"], case["output_sha256"], iterations, cpu, mode):
        raise ValueError(f"worker or fixture identity drift: {argv}")
    if (not report["owned_matches_into"] or report["owned_sha256"] != case["output_sha256"]
            or report["owned_bytes"] != report["output_bytes"]):
        raise ValueError(f"owned and caller-buffer pixels differ: {argv}")
    if len(report["samples_ns"]) != 3 or min(report["samples_ns"]) <= 0 or report["process_peak_rss_bytes"] <= 0:
        raise ValueError(f"missing timing or memory measurement: {argv}")
    return report


def audit(safe, fast, case):
    for scalar, zev in (safe, fast):
        if signature(scalar, AUDIT_FIELDS) != signature(zev, AUDIT_FIELDS):
            raise ValueError(f"output or allocation drift: {case['name']}")
    for arm in range(2):
        if signature(safe[arm], AUDIT_FIELDS | ALLOCATION_FIELDS) != signature(fast[arm], AUDIT_FIELDS | ALLOCATION_FIELDS):
            raise ValueError(f"pixels differ between optimization levels: {case['name']}")
        if fast[arm]["into_extrema"] is not None or fast[arm]["owned_extrema"] is not None:
            raise ValueError("timed worker must be built without extrema counters")
    for api in ("into", "owned"):
        for report in safe:
            if report[f"{api}_vector_blocks"] != case["i420_vector_blocks"]:
                raise ValueError(f"I420 route drift: {case['name']} {api}")
        scalar, zev = (report[f"{api}_extrema"] for report in safe)
        for route, baseline in scalar.items():
            counts = zev[route]
            expected_calls = 0 if "strided" in route else baseline["calls"]
            if baseline["zev_calls"] != 0 or counts != dict(baseline, zev_calls=expected_calls):
                raise ValueError(f"extrema audit drift: {case['name']} {api} {route}")


def summarize(case, kind, reports):
    medians = [[statistics.median(row[arm]["samples_ns"]) / row[arm]["iterations"] for row in reports]
               for arm in ("first", "second")]
    speedup = paired(*medians)
    rss = [row["second"]["process_peak_rss_bytes"] / row["first"]["process_peak_rss_bytes"] for row in reports]
    return {"case": case, "kind": kind, "scalar_ns": statistics.median(medians[0]),
            "candidate_ns": statistics.median(medians[1]), "speedup": speedup,
            "rss_ratio_min": min(rss), "rss_ratio_max": max(rss)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("consumer", type=Path)
    parser.add_argument("--skia", required=True, type=Path)
    parser.add_argument("--libavif", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--cpu", type=int, required=True)
    parser.add_argument("--pairs", type=int, default=31)
    args = parser.parse_args()
    if args.pairs < 1:
        parser.error("positive pair count required")
    workers = {mode: (args.consumer / mode / "bin/imx-avif-i420-real").resolve()
               for mode in ("ReleaseSafe", "ReleaseFast")}
    builds = {mode: sha(path) for mode, path in workers.items()}
    fixtures = EVIDENCE / "avif_inputs.json"
    roots = {"imx": args.consumer / "imx", "skia": args.skia, "libavif": args.libavif}
    args.output.mkdir(parents=True)
    audits, rows = [], []
    with (args.output / "avif_samples.ndjson").open("w", buffering=1) as raw:
        for case in json.loads(fixtures.read_text()):
            path = roots[case["repo"]] / case["path"]
            if path.stat().st_size != case["bytes"] or sha(path) != case["sha256"]:
                raise ValueError(f"fixture drift: {path}")
            safe, fast = ([run(worker, path, case, 1, args.cpu, mode) for mode in ("scalar", "zev")]
                          for worker in workers.values())
            audit(safe, fast, case)
            audits.append({"case": case["name"], "safe": safe, "fast": fast})
            print("audit", case["name"], safe[1]["into_extrema"], flush=True)
            for kind, candidate in (("aa", "scalar"), ("ab", "zev")):
                if not case["iterations"]:
                    continue
                reports = []
                for index in range(args.pairs):
                    order = [("first", "scalar"), ("second", candidate)]
                    if index % 2:
                        order.reverse()
                    sample = {arm: run(workers["ReleaseFast"], path, case, case["iterations"], args.cpu, mode)
                              for arm, mode in order}
                    if any(signature(value) != signature(fast[0]) for value in sample.values()):
                        raise ValueError(f"timed output or allocation drift: {case['name']}")
                    row = {"case": case["name"], "kind": kind, "pair": index,
                           "order": [arm for arm, _ in order], **sample}
                    print(json.dumps(row), file=raw)
                    reports.append(sample)
                result = summarize(case["name"], kind, reports)
                rows.append(result)
                print(json.dumps(result), flush=True)
    (args.output / "avif_audits.json").write_text(json.dumps(audits, indent=2) + "\n")
    samples = args.output / "avif_samples.ndjson"
    archive = write(samples.with_suffix(".ndjson.gz"), samples.read_text())
    samples.unlink()
    geomean = math.exp(statistics.mean(math.log(r["speedup"]["median_speedup"]) for r in rows if r["kind"] == "ab"))
    summary = {"cpu": args.cpu, "pairs_per_row": args.pairs, "worker_sha256": builds,
               "fixture_sha256": sha(fixtures), "archive": archive, "rows": rows, "ab_geomean": geomean}
    (args.output / "avif_summary.json").write_text(json.dumps(summary, indent=2) + "\n")


if __name__ == "__main__":
    main()
