"""Execute actual SVE lengths separately; no emulator throughput claims."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--runner", default="qemu-aarch64")
    parser.add_argument("--artifact", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    version = subprocess.run([args.runner, "--version"], text=True, encoding="utf-8",
                             errors="replace", capture_output=True, check=True, timeout=30).stdout
    evidence = {"schema": "zev.sve-execution/1", "status": "incomplete", "cases": [],
                "runner_version": version,
                "artifact_sha256": hashlib.sha256(args.artifact.read_bytes()).hexdigest()}
    cases = []
    identity = None
    configurations = [("max,sve-max-vq=1", 16, 0, "arm_sve"),
                      ("max,sve-max-vq=2", 32, 2, "arm_sve"),
                      ("max,sve-max-vq=4", 64, 3, "arm_sve"),
                      ("cortex-a53", 0, 0, "base")]
    for cpu, expected_vl, expected_changes, expected_profile in configurations:
        command = [args.runner, "-cpu", cpu, str(args.artifact)]
        case = {"cpu": cpu, "command": command, "expected_vl_bytes": expected_vl,
                "expected_vl_changes": expected_changes, "expected_profile": expected_profile}
        cases.append(case)
        evidence["cases"] = cases
        try:
            result = subprocess.run(command, text=True, encoding="utf-8", errors="replace",
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
        except subprocess.TimeoutExpired:
            case["timeout"] = True
            args.output.write_text(json.dumps(evidence, indent=2) + "\n")
            raise
        case.update(exit_code=result.returncode, output=result.stdout)
        report = re.search(r"sve execution hwcap=0x([0-9a-f]+) vl_bytes=(\d+) selected=(\w+) "
                           r"inputs=16416 protected_tails=(\d+) vl_changes=(\d+) calls=1 "
                           r"backend=(\w+) id=([0-9a-f]{64})", result.stdout)
        args.output.write_text(json.dumps(evidence, indent=2) + "\n")
        if (result.returncode or report is None or int(report[2]) != expected_vl
                or report[3] != expected_profile or int(report[4]) != (expected_vl or 16) * 2 + 1
                or int(report[5]) != expected_changes or report[6] != "stage2_llvm"
                or (identity is not None and report[7] != identity)):
            raise RuntimeError(cpu + ": " + result.stdout)
        identity = report[7]
        print(report[0], flush=True)
    evidence.update(status="passed", build_id=identity,
                    scope="actual active lanes at 128/256/512 bits, changed thread VL with the original Plan, "
                          "protected tails and absent-SVE fallback; no hardware throughput")
    args.output.write_text(json.dumps(evidence, indent=2) + "\n")


if __name__ == "__main__":
    main()
