"""Recompute selected RGBA samples and verify all preserved candidate files."""
import gzip
import hashlib
import json
from pathlib import Path
import statistics
import tarfile

from comparison.stats import paired, percentile


def main():
    root = Path(__file__).resolve().parents[1] / "docs/evidence/interleaved"
    index = json.loads((root / "archive.json").read_text())
    archive = root / "measurements.tar.gz"
    assert hashlib.sha256(archive.read_bytes()).hexdigest() == index["archive_sha256"]
    with tarfile.open(archive, "r:gz") as tar:
        entries = {m.name: tar.extractfile(m).read() for m in tar.getmembers() if m.isfile()}
    expected = {run + "/" + name: digest for run, data in index["runs"].items() for name, digest in data["files"].items()}
    assert set(entries) == set(expected)
    for name, digest in expected.items():
        assert hashlib.sha256(entries[name]).hexdigest() == digest, name
    selected = index["selected"]
    summary = json.loads(entries[selected + "/summary.json"])
    assert summary == json.loads((root / "summary.json").read_text())
    instructions = json.loads((root / "consumer_instructions.json").read_text())
    assert summary["artifact_sha256"] == instructions["artifact_sha256"]
    assert summary["status"] == instructions["status"] == "passed"
    modes = ["zig_auto", "zev", "interleaved", "packed_tail", "highway", "fearless"]
    lengths = {0, 4, 60, 64, 68, 252, 256, 260, 4096, 65536, 1048576}
    assert set(map(int, summary["lengths"])) == lengths
    count = 0
    for process in range(5):
        rows = [json.loads(line) for line in gzip.decompress(entries[f"{selected}/process-{process}.jsonl.gz"]).splitlines()]
        metadata = [r for r in rows if r["type"] == "metadata"]
        assert len(metadata) == len(lengths) and {m["length"] for m in metadata} == lengths
        assert len(rows) == len(lengths) * (1 + 20 * len(modes))
        for meta in metadata:
            length = meta["length"]
            assert meta["modes"] == modes and meta["rounds"] == 20
            samples = [r for r in rows if r["type"] == "sample" and r["length"] == length]
            assert len(samples) == 20 * len(modes)
            for i, sample in enumerate(samples):
                round_index, position = divmod(i, len(modes))
                expected_mode = modes[(round_index + (position if round_index % 2 == 0 else len(modes) - 1 - position)) % len(modes)]
                assert (sample["round"], sample["position"], sample["mode"]) == (round_index, position, expected_mode)
                assert sample["iterations"] == meta["iterations"] and sample["ns"] > 0
                assert sample["output_verified"] and sample["result"] == length * meta["iterations"]
            values = {mode: [r["ns"] / r["iterations"] for r in samples if r["mode"] == mode] for mode in modes}
            archived = summary["lengths"][str(length)]["processes"][process]
            assert archived["process"] == process
            assert archived["timings"] == {m: {"median_ns": statistics.median(v), "p95_ns": percentile(v, .95)} for m, v in values.items()}
            assert archived["paired"] == {m + "/zev": paired(values[m], values["zev"]) for m in modes if m != "zev"}
            count += len(samples)
    print(f"interleaved evidence status=passed processes=5 samples={count} candidate_archives={len(index['runs'])}")


if __name__ == "__main__":
    main()
