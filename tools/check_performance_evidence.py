"""Validate the archived count-policy decision, without treating it as full design completion."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path
import tarfile
from comparison.stats import summarize, paired


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--directory", type=Path, default=Path("docs/evidence/count_calibration"))
    args = parser.parse_args()
    report = json.loads((args.directory / "summary.json").read_text())
    if report["schema"] != "zev.count-calibration/1": raise ValueError("unsupported calibration schema")
    if len(report["validation"]) < 5 or not report["critical"]: raise ValueError("independent validation or critical inputs are missing")
    if report["promote"]:
        if report["independent_process_pairs_vs_best_legal"]["ci95"][0] <= 1 or report["critical_regressions_over_3pct"]:
            raise ValueError("promotion does not satisfy the declared gate")
    elif report["default_library_policy_changed"]:
        raise ValueError("a rejected candidate changed default policy")
    archive_info = report["sample_archive"]
    archive_path = args.directory / archive_info["file"]
    if hashlib.sha256(archive_path.read_bytes()).hexdigest() != archive_info["sha256"]: raise ValueError("raw sample archive digest mismatch")
    corpora = {name: json.loads((Path("docs/evidence/count_corpus") / (name + ".json")).read_text()) for name in ["training", "validation"]}
    for name, manifest in corpora.items():
        bank = Path("docs/evidence/count_corpus") / manifest["bank"]
        if hashlib.sha256(bank.read_bytes()).hexdigest() != manifest["sha256"]: raise ValueError("frozen corpus digest mismatch")
    if {x["source"] for x in corpora["training"]["sources"]} & {x["source"] for x in corpora["validation"]["sources"]}:
        raise ValueError("training and validation sources overlap")
    records = [(entry["result"], "training") for entry in report["training"]]
    records += [(entry, "validation") for entry in report["validation"]]
    records += [(entry["result"], None) for entry in report["critical"]]
    validation_checked = []
    training_checked = []
    critical_checked = []
    with tarfile.open(archive_path, "r:gz") as archive:
        if len(archive.getmembers()) != archive_info["members"]: raise ValueError("missing raw samples")
        for record, corpus in records:
            compressed = archive.extractfile(record["file"]).read()
            if hashlib.sha256(compressed).hexdigest() != record["archive_sha256"]: raise ValueError("sample digest mismatch")
            raw = gzip.decompress(compressed)
            if hashlib.sha256(raw).hexdigest() != record["raw_sha256"]: raise ValueError("raw sample digest mismatch")
            checked = summarize([json.loads(line) for line in raw.decode().splitlines()])
            if checked["timings"] != record["timings"]: raise ValueError("stored statistics differ from raw samples")
            if corpus == "validation": validation_checked.append(checked)
            elif corpus == "training": training_checked.append(checked)
            else: critical_checked.append(checked)
            if corpus:
                manifest = corpora[corpus]
                info = checked["metadata"]
                if info["dataset_sha256"] != manifest["sha256"] or info["expected"] != manifest["expected_starts"]:
                    raise ValueError("samples do not match their frozen workload")
    eligible = [(entry, checked) for entry, checked in zip(report["training"], training_checked)
                if entry["threshold"] is not None and checked["paired"]["plan_baseline/plan_planned"]["ci95"][0] > 1]
    chosen = max(eligible, key=lambda pair: pair[1]["paired"]["plan_baseline/plan_planned"]["median_speedup"]) if eligible else next(pair for pair in zip(report["training"], training_checked) if pair[0]["threshold"] is None)
    if chosen[0]["threshold"] != report["chosen_threshold"]: raise ValueError("threshold was not selected from training evidence")
    references = ["baseline_object", "specialized_object", "native_inline", "highway_static", "highway_dynamic", "highway_native", "fearless_static", "fearless_dynamic"]
    reference = min(references, key=lambda mode: chosen[1]["timings"][mode]["median_ns"])
    if reference != report["reference_selected_on_training"]: raise ValueError("legal reference was not selected on training")
    plan = [entry["timings"]["plan_planned"]["median_ns"] for entry in validation_checked]
    for mode, field in [("plan_baseline", "independent_process_pairs_vs_baseline"), (reference, "independent_process_pairs_vs_best_legal")]:
        result = paired([entry["timings"][mode]["median_ns"] for entry in validation_checked], plan)
        if result != report[field]: raise ValueError("independent-process interval differs from raw evidence")
    regressions = [entry["length"] for entry, checked in zip(report["critical"], critical_checked)
                   if checked["paired"]["plan_baseline/plan_planned"]["ci95"][1] < 1 / 1.03]
    if regressions != report["critical_regressions_over_3pct"]: raise ValueError("critical regressions differ from raw evidence")
    print("Archived count policy validated: " + report["decision"] + "; other workload evidence remains separate")


if __name__ == "__main__":
    main()
