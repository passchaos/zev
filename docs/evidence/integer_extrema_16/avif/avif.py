"""Check and time the 16-word specialization in the same AVIF decoder binary."""

import argparse
import hashlib
import json
import math
from pathlib import Path
import statistics

from benchmark_avif_minmax import ALLOCATION_FIELDS, AUDIT_FIELDS, EVIDENCE, run, sha, signature, summarize
from comparison.archive import write

CONTROLS = {"csp0", "csp1", "csp2"}
ROUTE = "prediction_u16_len16"


def audit(case, safe, fast):
    for group in (safe, fast):
        assert signature(group[0], AUDIT_FIELDS) == signature(group[1], AUDIT_FIELDS)
    for previous, native in zip(safe, fast):
        assert signature(previous, AUDIT_FIELDS | ALLOCATION_FIELDS) == signature(
            native, AUDIT_FIELDS | ALLOCATION_FIELDS)
        assert all(native[api + "_extrema"] is None for api in ("into", "owned"))
    for api in ("into", "owned"):
        for report in safe:
            assert report[f"{api}_vector_blocks"] == case["i420_vector_blocks"]
        reference, candidate = (report[f"{api}_extrema"] for report in safe)
        assert reference.keys() == candidate.keys()
        calls = candidate[ROUTE]["calls"]
        assert candidate[ROUTE]["samples"] == 16 * calls
        assert candidate[ROUTE]["zev_calls"] == calls
        assert calls <= candidate["prediction_u16"]["calls"]
        if case["name"] in CONTROLS:
            assert calls == 12
        for route, stats in candidate.items():
            assert stats["previous_calls"] == 0
            expected = calls if route in (ROUTE, "prediction_u16") else 0
            assert reference[route] == dict(stats, previous_calls=expected)
    return safe[1]["into_extrema"][ROUTE]["calls"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("consumer", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--skia", type=Path, required=True)
    parser.add_argument("--libavif", type=Path, required=True)
    parser.add_argument("--cpu", default=8, type=int)
    parser.add_argument("--pairs", default=21, type=int)
    args = parser.parse_args()
    if args.pairs < 1:
        parser.error("positive pair count required")
    workers = {label: (args.consumer / label / "bin/imx-avif-i420-real").resolve()
               for label in ("ReleaseSafe", "ReleaseFast")}
    build_hashes = {mode: sha(worker) for mode, worker in workers.items()}
    fixtures = EVIDENCE / "avif_inputs.json"
    paths = {"imx": args.consumer / "imx", "skia": args.skia, "libavif": args.libavif}
    args.output.mkdir(parents=True)
    audits, workloads = [], []
    for case in json.loads(fixtures.read_text()):
        file = paths[case["repo"]] / case["path"]
        assert sha(file) == case["sha256"] and file.stat().st_size == case["bytes"]
        safe, fast = ([run(worker, file, case, 1, args.cpu, mode) for mode in ("previous", "zev")]
                      for worker in workers.values())
        count = audit(case, safe, fast)
        audits.append({"case": case["name"], "native_calls": count, "safe": safe, "fast": fast})
        print("audit", case["name"], count, flush=True)
        if case["iterations"] and count:
            workloads.append((case, file, signature(fast[0])))
    assert workloads
    (args.output / "avif_audits.json").write_text(json.dumps(audits, indent=2) + "\n")
    rows = []
    samples = args.output / "avif_samples.ndjson"
    with samples.open("w", buffering=1) as raw:
        for case, file, expected in workloads:
            for kind, candidate in (("aa", "previous"), ("ab", "zev")):
                reports = []
                for index in range(args.pairs):
                    order = [("first", "previous"), ("second", candidate)]
                    if index % 2:
                        order.reverse()
                    sample = {arm: run(workers["ReleaseFast"], file, case, case["iterations"], args.cpu, mode)
                              for arm, mode in order}
                    assert all(signature(value) == expected for value in sample.values())
                    row = {"case": case["name"], "kind": kind, "pair": index,
                           "order": [arm for arm, _ in order], **sample}
                    print(json.dumps(row), file=raw)
                    reports.append(sample)
                result = summarize(case["name"], kind, reports)
                result["previous_ns"] = result.pop("scalar_ns")
                rows.append(result)
                print(json.dumps(result), flush=True)
    archive = write(samples.with_suffix(".ndjson.gz"), samples.read_text())
    samples.unlink()
    gmean = math.exp(statistics.mean(math.log(r["speedup"]["median_speedup"]) for r in rows if r["kind"] == "ab"))
    summary = {"cpu": args.cpu, "pairs_per_row": args.pairs, "worker_sha256": build_hashes,
               "fixture_sha256": hashlib.sha256(fixtures.read_bytes()).hexdigest(),
               "archive": archive, "rows": rows, "ab_geomean": gmean}
    (args.output / "avif_summary.json").write_text(json.dumps(summary, indent=2) + "\n")


if __name__ == "__main__":
    main()
