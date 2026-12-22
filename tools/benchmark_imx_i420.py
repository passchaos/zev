"""Replay the frozen imx YUV cases with two public conversion workers."""
import argparse
import gzip
import hashlib
import json
import math
from pathlib import Path
import statistics
import subprocess

from comparison.stats import paired


TIMING = {"samples_ns", "per_encode_ns", "timing", "process_peak_rss_bytes"}
IDENTITIES = ("source_sha256", "output_sha256", "output_checksum64", "output_bytes", "name")


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run(binary, row, cpu, iterations):
    argv = ["taskset", "-c", str(cpu), str(binary.resolve()), "--case", str(row["case"]),
            "--rounds", "3", "--iterations", str(iterations)]
    child = json.loads(subprocess.check_output(argv, timeout=30))
    if (child["case"], child["cpu"], child["rounds"], child["iterations"]) != (row["case"], cpu, 3, iterations):
        raise ValueError("worker invocation mismatch")
    if any(child[key] != row["pilot"][key] for key in IDENTITIES):
        raise ValueError("worker output or input differs from the frozen plan")
    times = child["per_encode_ns"]
    if len(times) != 3 or any(len(phase) != iterations or min(phase) <= 0 for phase in times):
        raise ValueError("incomplete child timings")
    if child["samples_ns"] != [sum(phase) for phase in times]:
        raise ValueError("phase timing mismatch")
    return child


def validate_pair(before, after):
    if {k: v for k, v in before.items() if k not in TIMING} != {k: v for k, v in after.items() if k not in TIMING}:
        raise ValueError("paired output, build target, or allocation metrics differ")


def median(child):
    return statistics.median(value for phase in child["per_encode_ns"] for value in phase)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--before", required=True, type=Path)
    parser.add_argument("--after", required=True, type=Path)
    parser.add_argument("--plan", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--cpu", type=int, default=8)
    parser.add_argument("--pairs", type=int, default=21)
    args = parser.parse_args()
    if args.pairs < 9 or args.pairs % 2 == 0:
        parser.error("use an odd number of at least nine pairs")
    plan = json.loads(args.plan.read_bytes())
    args.output.mkdir(parents=True)
    info = {"schema": "zev.imx-i420-paired/1", "cpu": args.cpu, "pairs": args.pairs,
            "plan_sha256": sha(args.plan), "before_sha256": sha(args.before), "after_sha256": sha(args.after),
            "controls": [], "aa": [], "ab": []}
    target = [row for row in plan["rows"] if row["pilot"]["name"].startswith("i420_8u16_19")
              and row["pilot"]["siting"] == "unknown" and not row["pilot"]["scaled"]]
    if len(plan["rows"]) != 22 or len(target) != 12:
        raise ValueError("expected the frozen 12 target and ten control cases")
    with (args.output / "samples.ndjson.gz").open("wb") as raw, gzip.GzipFile(fileobj=raw, mode="wb", mtime=0) as samples:
        def sample(cohort, case, index, order, before, after):
            validate_pair(before, after)
            samples.write((json.dumps({"cohort": cohort, "case": case, "pair": index, "order": order,
                                       "before": before, "after": after}) + "\n").encode())

        for row in plan["rows"]:
            if row in target:
                continue
            before, after = [run(binary, row, args.cpu, 1) for binary in (args.before, args.after)]
            sample("control", row["case"], 0, [0, 1], before, after)
            info["controls"].append(row["case"])
        for cohort, candidate in (("aa", args.before), ("ab", args.after)):
            for row in target:
                values = [[], []]
                rss = []
                iterations = min(5, row["iterations"])
                for index in range(args.pairs):
                    order = [1, 0] if index % 2 else [0, 1]
                    children = [None, None]
                    for slot in order:
                        children[slot] = run((args.before, candidate)[slot], row, args.cpu, iterations)
                    before, after = children
                    sample(cohort, row["case"], index, order, before, after)
                    for times, child in zip(values, children):
                        times.append(median(child))
                    rss.append(after["process_peak_rss_bytes"] / before["process_peak_rss_bytes"])
                result = {"case": row["case"], "name": row["pilot"]["name"], "iterations": iterations,
                          "before_ns": statistics.median(values[0]), "after_ns": statistics.median(values[1]),
                          "paired": paired(*values), "rss": [min(rss), max(rss)]}
                info[cohort].append(result)
                print(cohort, result["name"], result["paired"], flush=True)
    for cohort in ("aa", "ab"):
        info[cohort + "_geomean"] = math.exp(statistics.mean(math.log(r["paired"]["median_speedup"]) for r in info[cohort]))
    info["sample_sha256"] = sha(args.output / "samples.ndjson.gz")
    (args.output / "summary.json").write_text(json.dumps(info, indent=2) + "\n")


if __name__ == "__main__":
    main()
