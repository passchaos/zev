"""Sweep every element-aligned address for one 32-byte u16 word slice."""

import argparse
from collections import defaultdict
import gzip
import hashlib
import json
from pathlib import Path
import shutil
import statistics
import subprocess
import tempfile

from comparison.stats import paired

MODES = ("scalar", "highway", "highway2", "highway4", "zev_native", "previous_a", "previous_b")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--cpu", type=int, required=True)
    args = parser.parse_args()
    rounds, processes = 14, 3
    report = {"cpu": args.cpu, "rounds": rounds, "processes": processes, "length": 16,
              "binary_sha256": hashlib.sha256(args.binary.read_bytes()).hexdigest(), "rows": []}
    args.output.mkdir(parents=True)
    # The archived worker may have lost its execute permission during export.
    with tempfile.TemporaryDirectory(prefix="zev-extrema-alignment-") as directory:
        binary = Path(directory) / "extrema"
        shutil.copyfile(args.binary, binary)
        binary.chmod(0o700)
        collect(args, binary, rounds, processes, report)


def collect(args, binary, rounds, processes, report):
    expected = set()
    archive = args.output / "alignment.ndjson.gz"
    with archive.open("wb") as raw, gzip.GzipFile(filename="", fileobj=raw, mode="wb", mtime=0) as out:
        for offset in range(32):
            stats = []
            for process in range(processes):
                cmd = ["taskset", "-c", str(args.cpu), str(binary), "u16", "16", str(rounds), str(offset)]
                samples = list(map(json.loads, subprocess.check_output(cmd, text=True, timeout=30).splitlines()))
                assert len(samples) == rounds * len(MODES)
                times = defaultdict(list)
                for index, sample in enumerate(samples):
                    turn, position = divmod(index, len(MODES))
                    mode = MODES[(turn // 2 + (len(MODES) - 1 - position if turn % 2 else position)) % len(MODES)]
                    assert (sample["round"], sample["mode"], sample["line_offset"]) == (turn, mode, offset * 2)
                    assert sample["ns"] > 0 and sample["iterations"] == 100_000
                    expected.add((sample["minimum"], sample["maximum"]))
                    times[mode].append(sample["ns"] / sample["iterations"])
                    out.write((json.dumps(dict(sample, process=process)) + "\n").encode())
                assert len(expected) == 1
                reference = min(("highway", "highway2", "highway4"), key=lambda m: statistics.median(times[m]))
                stats.append({"aa": paired(times["previous_a"], times["previous_b"]),
                              "ab": paired(times["previous_a"], times["zev_native"]),
                              "highway_mode": reference, "highway": paired(times[reference], times["zev_native"]),
                              "median_ns": {mode: statistics.median(samples) for mode, samples in times.items()}})
            report["rows"].append({"line_offset": offset * 2, "processes": stats})
    report["samples_sha256"] = hashlib.sha256(archive.read_bytes()).hexdigest()
    (args.output / "alignment.json").write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
