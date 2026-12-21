"""Validate real Huffman corpus, single-version delivery, and interleaved samples."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path
import tarfile
from comparison.stats import summarize


def sha(data):
    return hashlib.sha256(data).hexdigest()


def check(directory, check_sources=False):
    repo = Path(__file__).resolve().parents[1]
    summary = json.loads((directory / "summary.json").read_text())
    environment = json.loads((directory / "environment.json").read_text())
    if not summary.get("complete") or summary.get("schema") != "zev.huffman-comparison/1": raise ValueError("incomplete Huffman comparison")
    if any(command["exit_code"] for command in environment["commands"]): raise ValueError("failed build command")
    if "single-version Huffman group retained" not in environment["scope"]: raise ValueError("missing single-version decision")
    corpus_path = repo / "docs/evidence/huffman_corpus/manifest.json"
    if sha(corpus_path.read_bytes()) != environment["corpus_sha256"]: raise ValueError("corpus manifest changed")
    corpus = json.loads(corpus_path.read_text())
    if len(corpus["cases"]) != 4: raise ValueError("missing real compressed cases")
    for case in corpus["cases"]:
        for receipt in case["files"].values():
            raw = (corpus_path.parent / receipt["file"]).read_bytes()
            if sha(raw) != receipt["sha256"] or len(raw) != receipt["bytes"]: raise ValueError("corpus member changed")
        if sum(case["lengths"]) != case["files"]["streams"]["bytes"] or case["tree_encoding"] != "fse": raise ValueError("incorrect real stream geometry")
    vendor_path = repo / "bench/reference/vort_huffman/provenance.json"
    if sha(vendor_path.read_bytes()) != environment["vendor_sha256"]: raise ValueError("vendor provenance changed")
    for entry in json.loads(vendor_path.read_text())["files"]:
        if sha((repo / entry["vendored"]).read_bytes()) != entry["runtime_sha256"]: raise ValueError("vendored runtime changed")
    if check_sources:
        for name, digest in environment["source_file_sha256"].items():
            if sha((repo / name).read_bytes()) != digest: raise ValueError("source changed since sampling: " + name)
    if "isa_audit_report" in environment:
        receipt = environment["isa_audit_report"]
        path = directory / receipt["file"]
        if sha(path.read_bytes()) != receipt["sha256"] or json.loads(path.read_text())["status"] != "passed": raise ValueError("ISA report mismatch")
    archive_path = directory / summary["sample_archive"]["file"]
    if sha(archive_path.read_bytes()) != summary["sample_archive"]["sha256"]: raise ValueError("sample archive changed")
    observed, identities = set(), set()
    with tarfile.open(archive_path, "r:gz") as archive:
        names = [member.name for member in archive.getmembers()]
        if len(names) != len(set(names)) or sorted(names) != sorted(result["file"] for result in summary["results"]): raise ValueError("incomplete or duplicated sample members")
        for result in summary["results"]:
            compressed = archive.extractfile(result["file"]).read()
            raw = gzip.decompress(compressed)
            if sha(compressed) != result["archive_sha256"] or sha(raw) != result["raw_sha256"]: raise ValueError("raw sample changed")
            actual = summarize([json.loads(line) for line in raw.splitlines()])
            for key, value in actual.items():
                if value != result[key]: raise ValueError("recomputed sample mismatch: " + key)
            info = actual["metadata"]
            if info["kernel"] != "huffman" or len(info["modes"]) != 8 or not info["output_validation"]: raise ValueError("invalid comparison paths")
            if info["single_mode"] != "direct" or info["single_plan_bytes"] != 0 or info["single_selected"] != "base" or len(info["single_object_ids"]) != 1:
                raise ValueError("single-version group acquired an extra variant")
            if info["planned_selected"] != "base": raise ValueError("uncalibrated experimental promotion")
            if info["case_index"] < 4:
                expected = corpus["cases"][info["case_index"]]
                if info["case"] != expected["name"] or info["output_bytes"] != expected["output_bytes"]: raise ValueError("real corpus case mismatch")
            key = (info["case_index"], result["process"])
            if key in observed: raise ValueError("duplicate independent process")
            observed.add(key); identities.add((info["single_build_id"], info["build_id"]))
    expected = {(case, process) for case in environment["cases"] for process in range(environment["independent_processes_per_case"])}
    if observed != expected or len(identities) != 1: raise ValueError("incomplete process matrix or build identity")
    return {"status": "passed", "real_cases": 4, "total_cases": len(environment["cases"]), "processes": len(observed), "decision": "single-version retained; no frozen workload promotion"}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("directory", type=Path, nargs="?", default=Path(__file__).resolve().parents[1] / "docs/evidence/comparison_huffman_final")
    parser.add_argument("--check-sources", action="store_true")
    args = parser.parse_args()
    print(json.dumps(check(args.directory, args.check_sources)))


if __name__ == "__main__":
    main()
