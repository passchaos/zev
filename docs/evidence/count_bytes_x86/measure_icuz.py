"""Measure one ICUZ row with balanced same-ELF A/A and A/B orders."""
import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path
import statistics
import subprocess

from stats import paired


MODES = ("fixed32_a", "fixed32_b", "zev")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--elf", type=Path, required=True)
    parser.add_argument("--cpu", type=int, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--case", default="mixed-32768")
    parser.add_argument("--op", choices=("count", "sort_key", "elements"), default="elements")
    parser.add_argument("--rounds", type=int, default=12)
    args = parser.parse_args()
    cycle = 2 * len(MODES)
    if args.cpu not in os.sched_getaffinity(0) or args.rounds < cycle or args.rounds % cycle:
        parser.error(f"use an available CPU and a positive multiple of {cycle} rounds")

    elf = args.elf.resolve()
    args.output.mkdir(parents=True)
    os.sched_setaffinity(0, {args.cpu})
    timings = {mode: [] for mode in MODES}
    identity = None
    raw_path = args.output / "samples.ndjson.gz"
    with raw_path.open("wb") as raw, gzip.GzipFile(fileobj=raw, mode="wb", mtime=0) as archive:
        for round_no in range(args.rounds):
            for position in range(len(MODES)):
                offset = position if round_no % 2 == 0 else len(MODES) - 1 - position
                mode = MODES[(round_no // 2 + offset) % len(MODES)]
                sample = json.loads(subprocess.check_output(
                    [elf, "measure", mode, args.case, args.op], timeout=120, text=True,
                ))
                if (sample["mode"], sample["case"], sample["op"]) != (mode, args.case, args.op):
                    raise ValueError("unexpected worker row")
                if min(sample["ns"], sample["iterations"], sample["length"]) <= 0:
                    raise ValueError("invalid timing or size")
                observed = (sample["length"], sample["iterations"], sample["result"])
                if identity is None:
                    identity = observed
                if identity != observed:
                    raise ValueError("worker result differs across modes")
                timings[mode].append(sample["ns"] / sample["iterations"])
                archive.write((json.dumps(dict(sample, round=round_no, position=position)) + "\n").encode())

    summary = {
        "schema": "zev.icuz-x86-count/1",
        "cpu": args.cpu,
        "case": args.case,
        "op": args.op,
        "rounds": args.rounds,
        "length": identity[0],
        "iterations": identity[1],
        "result": identity[2],
        "elf_sha256": hashlib.sha256(elf.read_bytes()).hexdigest(),
        "samples_sha256": hashlib.sha256(raw_path.read_bytes()).hexdigest(),
        "median_ns": {mode: statistics.median(values) for mode, values in timings.items()},
        "aa": paired(timings["fixed32_a"], timings["fixed32_b"]),
        "ab": paired(timings["fixed32_a"], timings["zev"]),
    }
    (args.output / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main()
