"""Recompute archived lexical comparisons; synthetic evidence cannot promote policy."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path
import tarfile
from comparison.stats import summarize


def digest(data):
    return hashlib.sha256(data).hexdigest()


def check(directory, check_sources=False):
    summary = json.loads((directory / "summary.json").read_text())
    environment = json.loads((directory / "environment.json").read_text())
    if summary.get("schema") != "zev.comparison-summary/1" or not summary.get("complete"):
        raise ValueError("incomplete lexical comparison")
    build = environment["build"]
    if build["workload"] != "lexical" or "no default-policy promotion" not in environment["scope"]:
        raise ValueError("lexical evidence must retain its declared scope")
    if build["isa_audit"] != "isolated Zev direct/runtime consumers passed":
        raise ValueError("missing isolated consumer ISA audit")
    if any(command["exit_code"] for command in build["commands"]):
        raise ValueError("failed comparison build command")
    if check_sources:
        repo = Path(__file__).resolve().parents[1]
        for name, expected in build["source_file_sha256"].items():
            if digest((repo / name).read_bytes()) != expected:
                raise ValueError("source has changed since sampling: " + name)
    receipt = summary["sample_archive"]
    archive_path = directory / receipt["file"]
    if digest(archive_path.read_bytes()) != receipt["sha256"]:
        raise ValueError("sample archive digest mismatch")
    shapes, identities = {}, set()
    count = 0
    with tarfile.open(archive_path, "r:gz") as archive:
        names = [member.name for member in archive.getmembers()]
        expected_names = [row["file"] for row in summary["results"]]
        if len(set(names)) != len(names) or sorted(names) != sorted(expected_names) or len(names) != receipt["members"]:
            raise ValueError("missing, duplicate or unexpected archive members")
        for result in summary["results"]:
            compressed = archive.extractfile(result["file"]).read()
            raw = gzip.decompress(compressed)
            if digest(compressed) != result["archive_sha256"] or digest(raw) != result["raw_sha256"]:
                raise ValueError("raw sample digest mismatch")
            actual = summarize([json.loads(line) for line in raw.splitlines()])
            for key, value in actual.items():
                if value != result[key]: raise ValueError("recomputed statistics mismatch: " + key)
            info = actual["metadata"]
            if info["kernel"] != "lexicalMeans" or info["verified_inputs"] != 8580 or not info["bitwise_output_validation"]:
                raise ValueError("missing full lexical correctness matrix")
            if len(info["modes"]) != 14 or "fixed8_inline" not in info["modes"] or "fixed32_inline" in info["modes"]:
                raise ValueError("incorrect lexical comparison paths")
            if info["prefer_from"] is not None or info["planned_selected"] != "base":
                raise ValueError("uncalibrated lexical policy was promoted")
            shape = (info["width"], info["tokens"], info["rows"], info["offset"])
            processes = shapes.setdefault(shape, set())
            if result["process"] in processes: raise ValueError("duplicate process for shape")
            processes.add(result["process"])
            identities.add(info["build_id"])
            count += 1
    processes = set(range(environment["independent_processes_per_case"]))
    if not shapes or len(identities) != 1 or any(value != processes for value in shapes.values()):
        raise ValueError("inconsistent independent-process matrix or kernel identity")
    return {"status": "passed", "shapes": len(shapes), "processes_per_shape": len(processes), "archives": count,
            "policy": "baseline retained; frozen real workload validation not_run"}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("directory", type=Path, nargs="?", default=Path(__file__).resolve().parents[1] / "docs/evidence/comparison_lexical")
    parser.add_argument("--check-sources", action="store_true")
    args = parser.parse_args()
    print(json.dumps(check(args.directory, args.check_sources)))


if __name__ == "__main__":
    main()
