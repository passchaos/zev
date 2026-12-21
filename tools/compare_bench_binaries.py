"""Interleave prebuilt old/new artifacts; preserve every run before summarizing."""
import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import subprocess
from comparison.build import sha
from comparison.stats import paired, summarize
from comparison.archive import write as archive, pack


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--original", type=Path, required=True)
    parser.add_argument("--candidate", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--lengths", default="0,1,7,15,16,17,31,32,33,63,64,65,127,128,129,511,512,513,4096,32768,2097152,67108864")
    parser.add_argument("--pairs", type=int, default=7)
    parser.add_argument("--rounds", type=int, default=26)
    parser.add_argument("--sample-ns", type=int, default=100_000)
    parser.add_argument("--offset", type=int, default=1)
    args = parser.parse_args()
    if (args.output / "summary.json").exists(): parser.error("use a new output directory to preserve previous measurements")
    args.output.mkdir(parents=True, exist_ok=True)
    binaries = {"original": args.original.resolve(), "candidate": args.candidate.resolve()}
    results = []
    metadata = {"recorded_at": datetime.now(timezone.utc).isoformat(), "artifacts": {key: {"path": str(path), "sha256": sha(path)} for key, path in binaries.items()},
                "protocol": "separate processes, AB on even trials and BA on odd trials; each process rotates all modes", "pairs": args.pairs}
    (args.output / "environment.json").write_text(json.dumps(metadata, indent=2) + "\n")
    for length in map(int, args.lengths.split(",")):
        print(f"Interleaving length={length}", flush=True)
        rows = {name: [] for name in binaries}
        trials = []
        for trial in range(args.pairs):
            order = ["original", "candidate"] if trial % 2 == 0 else ["candidate", "original"]
            for name in order:
                result = subprocess.run([str(binaries[name]), str(length), str(args.rounds), str(args.sample_ns), str(args.offset)], text=True, capture_output=True)
                path = args.output / f"len-{length}-trial-{trial}-{name}.ndjson.gz"
                trials.append(dict(archive(path, result.stdout), trial=trial, artifact=name))
                if result.returncode:
                    (args.output / "failure.json").write_text(json.dumps({"length": length, "trial": trial, "artifact": name, "stderr": result.stderr}, indent=2) + "\n")
                    raise RuntimeError(result.stderr)
                rows[name].append(summarize([json.loads(line) for line in result.stdout.splitlines()]))
        changes = {}
        for mode in rows["original"][0]["timings"]:
            old = [row["timings"][mode]["median_ns"] for row in rows["original"]]
            new = [row["timings"][mode]["median_ns"] for row in rows["candidate"]]
            changes[mode] = dict(paired(old, new), original_medians_ns=old, candidate_medians_ns=new,
                                 all_candidate_below_all_original=max(new) < min(old), regression_over_3pct=paired(old, new)["ci95"][1] < 1 / 1.03)
        results.append({"length": length, "offset": args.offset, "changes": changes, "trials": trials})
        print("  Plan", changes["plan_baseline"]["median_speedup"], "CI", changes["plan_baseline"]["ci95"], flush=True)
        (args.output / "summary.json").write_text(json.dumps({"schema": "zev.artifact-comparison/1", "complete": False, "results": results}, indent=2) + "\n")
    primary = ["baseline_inline", "plan_baseline", "plan_available", "native_inline"]
    regressions = [(row["length"], mode) for row in results for mode in primary if row["changes"][mode]["regression_over_3pct"]]
    (args.output / "summary.json").write_text(json.dumps({"schema": "zev.artifact-comparison/1", "complete": True, "primary_modes": primary,
                                                          "reproducible_regressions_over_3pct": regressions, "results": results}, indent=2) + "\n")
    pack(args.output)
    print(f"Archived all {len(results)} cases; reproducible >3% regressions: {regressions}", flush=True)


if __name__ == "__main__":
    main()
