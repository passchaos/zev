"""Prove scalar and SIMD modules validate separately before host selection."""
import argparse
import hashlib
import json
import re
from pathlib import Path
import subprocess


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--runner", required=True)
    parser.add_argument("--scalar", type=Path, required=True)
    parser.add_argument("--simd", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--optimize", default="unspecified")
    args = parser.parse_args()
    records = []
    for name, module, disabled, expected_success in [("scalar_without_simd", args.scalar, True, True),
                                                    ("simd_enabled", args.simd, False, True),
                                                    ("simd_disabled_rejection", args.simd, True, False)]:
        argv = [args.runner, "run"] + (["-W", "simd=n", "-W", "relaxed-simd=n"] if disabled else []) + [str(module)]
        result = subprocess.run(argv, text=True, capture_output=True)
        records.append({"case": name, "module_sha256": hashlib.sha256(module.read_bytes()).hexdigest(),
                        "argv": argv, "exit_code": result.returncode, "stdout": result.stdout, "stderr": result.stderr})
        args.output.write_text(json.dumps({"schema": "zev.wasm-execution/1", "status": "incomplete", "cases": records}, indent=2) + "\n")
        if expected_success != (result.returncode == 0):
            raise RuntimeError(name + ": " + result.stderr)
        if expected_success:
            output = result.stdout + result.stderr
            all_passed = re.search(r"^All (\d+) tests passed\.$", output, re.MULTILINE)
            counted = re.search(r"^(\d+) passed; (\d+) skipped; (\d+) failed\.$", output, re.MULTILINE)
            if all_passed:
                passed, skipped, failed = int(all_passed[1]), 0, 0
            elif counted:
                passed, skipped, failed = map(int, counted.groups())
            else:
                raise RuntimeError(name + ": missing Zig test summary")
            if not passed or failed:
                raise RuntimeError(name + ": Zig test summary did not pass")
            records[-1].update(tests_passed=passed, tests_skipped=skipped)
        if not expected_success and not any(word in result.stderr.lower() for word in ["simd", "v128"]):
            raise RuntimeError("SIMD-disabled failure did not identify a SIMD validation error")
    version = subprocess.check_output([args.runner, "--version"], text=True).strip()
    args.output.write_text(json.dumps({"schema": "zev.wasm-execution/1", "status": "passed", "runner": version, "optimize": args.optimize, "cases": records}, indent=2) + "\n")
    print("Scalar and SIMD modules executed; SIMD-disabled engine rejected the SIMD module")


if __name__ == "__main__":
    main()
