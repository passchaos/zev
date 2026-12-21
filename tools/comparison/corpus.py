"""Freeze disjoint real UTF-8 document-line workloads for offline calibration."""
from collections import Counter
import argparse
import hashlib
import json
from pathlib import Path
import struct

MAGIC = b"zev.lines/1".ljust(16, b"\0")


def freeze(repo, output, name, sources):
    if (output / (name + ".bank")).exists() or (output / (name + ".json")).exists():
        raise FileExistsError("choose a new output directory to preserve the frozen corpus")
    records, provenance = [], []
    for source in sources:
        raw = (repo / source).read_bytes()
        raw.decode("utf-8")
        lines = raw.splitlines(keepends=True)
        records.extend(lines)
        provenance.append({"source": source, "sha256": hashlib.sha256(raw).hexdigest(), "lines": len(lines)})
    blob = MAGIC + struct.pack("<Q", len(records)) + b"".join(struct.pack("<Q", len(line)) + line for line in records)
    path = output / (name + ".bank")
    path.write_bytes(blob)
    expected = sum(len(line.decode("utf-8")) for line in records)
    manifest = {"schema": "zev.line-corpus/1", "name": name, "bank": path.name,
                "sha256": hashlib.sha256(blob).hexdigest(), "sources": provenance, "calls": len(records),
                "bytes": sum(map(len, records)), "expected_starts": expected,
                "length_distribution": dict(sorted(Counter(map(len, records)).items())),
                "scope": "real document-line scan workload; not a production ICUZ call trace"}
    (output / (name + ".json")).write_text(json.dumps(manifest, indent=2) + "\n")
    return manifest


def main():
    repo = Path(__file__).resolve().parents[2]
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", type=Path, default=repo / "docs/evidence/count_corpus")
    output = parser.parse_args().output
    output.mkdir(parents=True, exist_ok=True)
    training = ["docs/design.md", "docs/intrinsics.md"]
    validation = ["README.md", "docs/evidence/real_workloads.md"]
    assert not set(training) & set(validation)
    for name, sources in [("training", training), ("validation", validation)]:
        result = freeze(repo, output, name, sources)
        print(name, result["calls"], "calls", result["bytes"], "bytes", result["sha256"])


if __name__ == "__main__":
    main()
