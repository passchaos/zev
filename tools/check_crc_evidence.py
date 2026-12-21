"""Recompute streaming CRC archives and enforce their declared sampling matrix."""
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
    summary = json.loads((directory / "summary.json").read_text())
    environment = json.loads((directory / "environment.json").read_text())
    if not summary.get("complete") or summary.get("schema") != "zev.comparison-summary/1": raise ValueError("incomplete CRC evidence")
    build = environment["build"]
    if build["workload"] != "crc" or build["isa_audit"] != "isolated Zev direct/auto consumers passed": raise ValueError("missing CRC build/audit")
    if "no default-policy promotion" not in environment["scope"] or not environment["fearless"].startswith("not_run"):
        raise ValueError("invalid CRC scope or unexecuted library claim")
    if any(command["exit_code"] for command in build["commands"]): raise ValueError("failed build command")
    if check_sources:
        repo = Path(__file__).resolve().parents[1]
        for name, digest in build["source_file_sha256"].items():
            if sha((repo / name).read_bytes()) != digest: raise ValueError("source changed: " + name)
    receipt = summary["sample_archive"]
    path = directory / receipt["file"]
    if sha(path.read_bytes()) != receipt["sha256"]: raise ValueError("archive digest mismatch")
    observed, identities = set(), set()
    with tarfile.open(path, "r:gz") as archive:
        names = [member.name for member in archive.getmembers()]
        expected_names = [row["file"] for row in summary["results"]]
        if sorted(names) != sorted(expected_names) or len(names) != len(set(names)) or len(names) != receipt["members"]:
            raise ValueError("incomplete or duplicated archive members")
        for result in summary["results"]:
            compressed = archive.extractfile(result["file"]).read()
            raw = gzip.decompress(compressed)
            if sha(compressed) != result["archive_sha256"] or sha(raw) != result["raw_sha256"]: raise ValueError("raw digest mismatch")
            actual = summarize([json.loads(line) for line in raw.splitlines()])
            for key, value in actual.items():
                if value != result[key]: raise ValueError("recomputed result mismatch: " + key)
            info = actual["metadata"]
            if info["verified_inputs"] != 17024 or not info["incremental_validation"] or len(info["modes"]) != 11:
                raise ValueError("missing CRC correctness matrix or paths")
            if info["prefer_from"] is not None or info["planned_selected"] != "base": raise ValueError("uncalibrated CRC policy promotion")
            if info["mode"] == "direct" and (info["selected"] != "base" or len(info["object_ids"]) != 1): raise ValueError("direct mode claims an extra variant")
            if info["rounds"] != environment["rounds"] or info["offset"] != environment["offset"] or info["previous"] != environment["previous"]:
                raise ValueError("sampling parameters changed")
            key = (info["kernel"], info["length"], result["process"])
            if key in observed: raise ValueError("duplicate independent process")
            observed.add(key); identities.add(info["build_id"])
    expected = {(kind, length, process) for kind in environment["polynomials"] for length in environment["lengths"] for process in range(environment["independent_processes_per_case"])}
    if observed != expected or len(identities) != 1: raise ValueError("incomplete independent-process matrix or build identity")
    return {"status": "passed", "polynomials": len(environment["polynomials"]), "lengths": len(environment["lengths"]), "processes": len(observed), "policy": "baseline retained; frozen workload validation not_run"}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("directory", type=Path, nargs="?", default=Path(__file__).resolve().parents[1] / "docs/evidence/comparison_crc")
    parser.add_argument("--check-sources", action="store_true")
    args = parser.parse_args()
    print(json.dumps(check(args.directory, args.check_sources)))


if __name__ == "__main__":
    main()
