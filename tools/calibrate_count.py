"""Fit on a frozen corpus, then evaluate an untouched corpus and critical lengths."""
import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import statistics
import subprocess
import tempfile
from comparison.archive import write, pack
from comparison.build import build
from comparison.stats import paired, summarize


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--highway", type=Path, required=True)
    parser.add_argument("--fearless", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--build-dir", type=Path)
    parser.add_argument("--thresholds", default="none,16,32,64,128,256,512")
    parser.add_argument("--rounds", type=int, default=28)
    parser.add_argument("--sample-ns", type=int, default=200_000)
    parser.add_argument("--validation-runs", type=int, default=5)
    args = parser.parse_args()
    if args.output.exists() and any(args.output.iterdir()): parser.error("use a new output directory")
    args.output.mkdir(parents=True, exist_ok=True)
    repo = Path(__file__).resolve().parents[1]
    corpus = repo / "docs/evidence/count_corpus"
    manifests = {name: json.loads((corpus / (name + ".json")).read_text()) for name in ["training", "validation"]}
    assert not {s["source"] for s in manifests["training"]["sources"]} & {s["source"] for s in manifests["validation"]["sources"]}
    directory = args.build_dir.resolve() if args.build_dir else Path(tempfile.mkdtemp(prefix="zev-count-calibration-"))
    directory.mkdir(parents=True, exist_ok=True)
    training = []

    def sample(executable, argv, label, manifest=None):
        result = subprocess.run([str(executable)] + argv, text=True, capture_output=True)
        receipt = write(args.output / (label + ".ndjson.gz"), result.stdout)
        if result.returncode:
            (args.output / "failure.json").write_text(json.dumps({"label": label, "exit_code": result.returncode, "stderr": result.stderr}, indent=2) + "\n")
            raise RuntimeError(result.stderr)
        summary = summarize([json.loads(line) for line in result.stdout.splitlines()])
        if manifest:
            info = summary["metadata"]
            assert info["dataset_sha256"] == manifest["sha256"]
            assert info["expected"] == manifest["expected_starts"]
            assert info["calls_per_iteration"] == manifest["calls"]
        summary.update(receipt)
        return summary

    # All compilation finishes before any independent validation run starts.
    for token in args.thresholds.split(","):
        threshold = None if token == "none" else int(token)
        print("Fit threshold", threshold, flush=True)
        executable, metadata = build(repo, directory, args.highway.resolve(), args.fearless.resolve(), args.zig, "clang++", "cargo", threshold)
        result = sample(executable, ["trace", str(corpus / "training.bank"), str(args.rounds), str(args.sample_ns)], "train-" + token, manifests["training"])
        training.append({"threshold": threshold, "artifact": str(executable), "build": metadata, "result": result})
        (args.output / "training.json").write_text(json.dumps(training, indent=2) + "\n")
        print("  Plan speedup", result["paired"]["plan_baseline/plan_planned"], flush=True)
    eligible = [entry for entry in training if entry["threshold"] is not None and entry["result"]["paired"]["plan_baseline/plan_planned"]["ci95"][0] > 1]
    chosen = max(eligible, key=lambda e: e["result"]["paired"]["plan_baseline/plan_planned"]["median_speedup"]) if eligible else next(entry for entry in training if entry["threshold"] is None)
    # Choose the legal reference using training only, avoiding holdout selection bias.
    references = ["baseline_object", "specialized_object", "native_inline", "highway_static", "highway_dynamic", "highway_native", "fearless_static", "fearless_dynamic"]
    reference = min(references, key=lambda mode: chosen["result"]["timings"][mode]["median_ns"])
    print("Frozen choice", chosen["threshold"], "reference", reference, flush=True)
    validation = []
    for run in range(args.validation_runs):
        print("Validate independent process", run, flush=True)
        validation.append(sample(Path(chosen["artifact"]), ["trace", str(corpus / "validation.bank"), str(args.rounds), str(args.sample_ns)], "validation-" + str(run), manifests["validation"]))
    plan = [entry["timings"]["plan_planned"]["median_ns"] for entry in validation]
    base = [entry["timings"]["plan_baseline"]["median_ns"] for entry in validation]
    best = [entry["timings"][reference]["median_ns"] for entry in validation]
    critical = []
    for length in [0, 1, 7, 15, 16, 31, 63, 64, 65, 127, 128, 129, 511, 512, 513, 4096, 32768, 2097152, 67108864]:
        print("Check critical length", length, flush=True)
        result = sample(Path(chosen["artifact"]), [str(length), str(args.rounds), str(args.sample_ns), "1"], "critical-" + str(length))
        ratio = result["paired"]["plan_baseline/plan_planned"]
        critical.append({"length": length, "result": result, "regression_over_3pct": ratio["ci95"][1] < 1 / 1.03})
    against_base, against_best = paired(base, plan), paired(best, plan)
    regressions = [entry["length"] for entry in critical if entry["regression_over_3pct"]]
    promote = chosen["threshold"] is not None and against_best["ci95"][0] > 1 and not regressions
    report = {"schema": "zev.count-calibration/1", "recorded_at": datetime.now(timezone.utc).isoformat(),
              "scope": "frozen real document-line scan, not a production ICUZ trace", "training": training,
              "chosen_threshold": chosen["threshold"], "reference_selected_on_training": reference,
              "validation": validation, "independent_process_pairs_vs_baseline": against_base,
              "independent_process_pairs_vs_best_legal": against_best, "critical": critical,
              "critical_regressions_over_3pct": regressions, "promote": promote,
              "default_library_policy_changed": False, "decision": "eligible only for this measured deployment" if promote else "retain conservative default"}
    (args.output / "summary.json").write_text(json.dumps(report, indent=2) + "\n")
    pack(args.output)
    print("Decision:", report["decision"], "best-legal CI", against_best["ci95"], "regressions", regressions, flush=True)


if __name__ == "__main__":
    main()
