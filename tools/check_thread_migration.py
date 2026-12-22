"""Require genuine native thread migration and distinguish probe from driver."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--artifact", type=Path, required=True)
    parser.add_argument("--expect-mode", choices=["probe", "driver"], required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    evidence = {"schema": "zev.thread-migration/1", "status": "incomplete", "mode": args.expect_mode,
                "artifact_sha256": hashlib.sha256(args.artifact.read_bytes()).hexdigest(), "cases": []}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    identity = None
    for mode in ["good", "bad"]:
        result = subprocess.run([str(args.artifact), mode], text=True, encoding="utf-8", errors="replace",
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30)
        evidence["cases"].append({"mode": mode, "exit_code": result.returncode, "output": result.stdout})
        args.output.write_text(json.dumps(evidence, indent=2) + "\n")
        if mode == "good":
            report = re.search(r"thread_migration mode=" + args.expect_mode + r" native_changed=yes hook=" +
                               ("dirOpenFile" if args.expect_mode == "probe" else "checkCancel") +
                               r" selected=(\w+) source_plan=valid foreign_host=rejected foreign_plan=rejected calls=1 id=([0-9a-f]{64})", result.stdout)
            if result.returncode or report is None or (args.expect_mode == "probe" and report[1] != "base"):
                raise RuntimeError(result.stdout)
            identity = report[2]
        else:
            report = re.search(r"thread_migration wrong_thread entries=0 id=([0-9a-f]{64})", result.stdout)
            if result.returncode != 77 or report is None or report[1] != identity:
                raise RuntimeError(result.stdout)
        print(result.stdout, end="", flush=True)
    evidence["status"] = "passed"
    args.output.write_text(json.dumps(evidence, indent=2) + "\n")


if __name__ == "__main__":
    main()
