"""Record real Linux affinity transitions and a changed-online fault injection."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--artifact", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    result = subprocess.run([str(args.artifact), "affinity"], text=True, encoding="utf-8",
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30)
    match = re.fullmatch(
        r"thread_affinity cpus=(\d+),(\d+) same_tid=yes restored=yes selected=(base|x86_v2) "
        r"process_calls=3 thread_calls=3 changed_online=injected fallback_calls=1 force=rejected "
        r"facts=floor id=([0-9a-f]{64}) thread_build=([0-9a-f]{64})\n?", result.stdout)
    passed = result.returncode == 0 and match is not None and int(match[1]) < int(match[2]) and match[4] != match[5]
    evidence = {"schema": "zev.thread-affinity/1", "status": "passed" if passed else "failed",
                "artifact_sha256": hashlib.sha256(args.artifact.read_bytes()).hexdigest(),
                "exit_code": result.returncode, "output": result.stdout}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(evidence, indent=2) + "\n")
    if not passed:
        raise RuntimeError(result.stdout)
    print(result.stdout, end="", flush=True)


if __name__ == "__main__":
    main()
