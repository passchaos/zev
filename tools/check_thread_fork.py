"""Exercise actual fork and generated runtime/direct thread Plan lifecycle."""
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
    evidence = {"schema": "zev.thread-fork/1", "status": "incomplete",
                "artifact_sha256": hashlib.sha256(args.artifact.read_bytes()).hexdigest(), "cases": []}
    def save():
        if args.output is not None:
            args.output.parent.mkdir(parents=True, exist_ok=True)
            args.output.write_text(json.dumps(evidence, indent=2) + "\n")
    for mode in ["fork", "fork-direct", "fork-bad", "fork-bad-direct"]:
        result = subprocess.run([str(args.artifact), mode], text=True, encoding="utf-8",
                                errors="replace", stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30)
        evidence["cases"].append({"mode": mode, "exit_code": result.returncode, "output": result.stdout})
        save()
        bad = "bad" in mode
        kind = "direct" if mode.endswith("direct") else "(runtime|direct)"
        parent = re.search(r"thread_plan fork mode=" + kind + r" stale_call=" +
                           ("blocked" if bad else "skipped") + r" parent=passed id=([0-9a-f]{64})", result.stdout)
        if result.returncode or parent is None:
            raise RuntimeError(mode + ": " + result.stdout)
        child = re.search(r"thread_plan wrong_thread entries=0 id=([0-9a-f]{64})" if bad else
                          r"thread_plan fork child cached_std=(stale|fresh) old_host=rejected old_plan=rejected fresh=passed id=([0-9a-f]{64})", result.stdout)
        if child is None or child.groups()[-1] != parent.groups()[-1]:
            raise RuntimeError(mode + ": missing child proof: " + result.stdout)
        print(mode + ": " + result.stdout, end="", flush=True)
    evidence["status"] = "passed"
    save()


if __name__ == "__main__":
    main()
