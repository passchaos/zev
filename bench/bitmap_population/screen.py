#!/usr/bin/env python3
"""Explicit one-shot SCREENING: CPU4/P + CPU24/E, two layouts, 1 process, 12 rounds."""

import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import time


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def timestamp():
    return datetime.now(timezone.utc).isoformat()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("experiment", type=Path, help="completed build.py output directory")
    args = parser.parse_args()
    experiment = args.experiment.resolve()
    manifest = json.loads((experiment / "manifest.json").read_text())
    for layout, entry in manifest["binaries"].items():
        if entry["check"]["status"] != "PASS" or sha256(experiment / entry["path"]) != entry["sha256"]:
            parser.error(f"failed check or changed ELF: {layout}")
    output = experiment / "screening"
    output.mkdir(exist_ok=False)  # Never overwrite, resume, or silently rerun.
    raw = output / "raw"
    raw.mkdir()
    metadata = {
        "classification": "SCREENING ONLY; not formal admission or Highway evidence",
        "started_utc": timestamp(), "cpus": {"4": "P (parent-specified)", "24": "E (parent-specified)"},
        "processes_per_cpu_layout": 1, "rounds": 12, "work": 8388608,
        "retries": 0, "manifest_sha256": sha256(experiment / "manifest.json"),
        "runner_sha256": sha256(Path(__file__)), "commands": [],
    }

    def save():
        (output / "run.json").write_text(json.dumps(metadata, indent=2, sort_keys=True) + "\n")

    def run(argv, stem, stdout_suffix=".stdout"):
        record = {"argv": [str(arg) for arg in argv], "cwd": str(experiment), "started_utc": timestamp(),
                  "stdout": stem + stdout_suffix, "stderr": stem + ".stderr"}
        metadata["commands"].append(record)
        save()
        start = time.monotonic()
        with (output / record["stdout"]).open("wb") as stdout, (output / record["stderr"]).open("wb") as stderr:
            try:
                result = subprocess.run(record["argv"], cwd=experiment, stdout=stdout, stderr=stderr)
                record["returncode"] = result.returncode
            except OSError as error:
                record["returncode"] = None
                record["exception"] = repr(error)
        record["finished_utc"] = timestamp()
        record["wall_seconds"] = time.monotonic() - start
        record["stdout_sha256"] = sha256(output / record["stdout"])
        record["stderr_sha256"] = sha256(output / record["stderr"])
        save()
        return record

    run(["lscpu"], "host-lscpu")
    run(["lscpu", "-e=CPU,CORE,SOCKET,ONLINE,MAXMHZ,MINMHZ"], "host-topology")
    (output / "host-cpuinfo.txt").write_bytes(Path("/proc/cpuinfo").read_bytes())
    (output / "host-load-before.txt").write_bytes(Path("/proc/loadavg").read_bytes())
    failures = []
    paths = []
    # Serial, exactly one process per pair. Reverse layout order on the E core.
    for cpu, layouts in ((4, ("old_new", "new_old")), (24, ("new_old", "old_new"))):
        for layout in layouts:
            stem = f"raw/cpu-{cpu}-{layout}-p0"
            argv = ["taskset", "-c", str(cpu), experiment / f"bitmap-{layout}",
                    "--rounds", "12", "--work", "8388608"]
            print(f"SCREENING cpu={cpu} layout={layout}, one process, no retries", flush=True)
            record = run(argv, stem, stdout_suffix=".csv")
            # Keep even failed/partial stdout under the exact logged name.
            paths.append(output / record["stdout"])
            if record["returncode"] != 0:
                failures.append(stem)
    (output / "host-load-after.txt").write_bytes(Path("/proc/loadavg").read_bytes())
    metadata["failed_measurements"] = failures
    if not failures:
        record = run([sys.executable, "-B", experiment / "harness/summarize.py", "--rounds", "12", *paths],
                     "summary", stdout_suffix=".csv")
        if record["returncode"] != 0:
            failures.append("summary-validation")
        else:
            record = run([sys.executable, "-B", experiment / "harness/report.py", output / "summary.csv"],
                         "SCREENING", stdout_suffix=".md")
            if record["returncode"] != 0:
                failures.append("report-validation")
    metadata["finished_utc"] = timestamp()
    metadata["status"] = "FAIL (retained, not retried)" if failures else "PASS (screening only)"
    save()
    print(f"{metadata['status']}: {output}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
