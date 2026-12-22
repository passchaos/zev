"""Actual cross-thread calls must fail before any kernel entry, in every mode."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--artifact", type=Path, required=True)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    cases = []
    good = subprocess.run([str(args.artifact), "good"], text=True, encoding="utf-8",
                          errors="replace", stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
    if good.returncode or not re.search(r"thread_plan mode=(runtime|direct) selected=\w+ cases=4128 "
                                       r"foreign_host=rejected shared=passed calls=1 id=[0-9a-f]{64}", good.stdout):
        raise RuntimeError(good.stdout)
    print(good.stdout, end="", flush=True)
    cases.append({"mode": "good", "exit_code": good.returncode, "output": good.stdout})
    for mode in ["bad", "bad-direct"]:
        result = subprocess.run([str(args.artifact), mode], text=True, encoding="utf-8",
                                errors="replace", stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30)
        if result.returncode != 77 or not re.search(r"thread_plan wrong_thread entries=0 id=[0-9a-f]{64}", result.stdout):
            raise RuntimeError(mode + ": " + result.stdout)
        print(mode + ": " + result.stdout, end="", flush=True)
        cases.append({"mode": mode, "exit_code": result.returncode, "output": result.stdout})
    if args.output is not None:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        report = {"schema": "zev.thread-plan-execution/1", "status": "passed", "cases": cases,
                  "artifact_sha256": hashlib.sha256(args.artifact.read_bytes()).hexdigest()}
        args.output.write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
