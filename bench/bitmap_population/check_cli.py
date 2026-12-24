#!/usr/bin/env python3
"""Validate integer arguments without entering correctness loops or timers."""
import argparse
from pathlib import Path
import subprocess


def check(binary):
    cases = 0
    for flag in ("--work", "--rounds"):
        for value in ("", "0", "-1", " -1", "\t-1", "+1", " 12", "12 ",
                      "1.0", "1e3", "0x10", "NaN", "18446744073709551616"):
            result = subprocess.run([str(binary), flag, value, "--help"], capture_output=True)
            if result.returncode != 1 or b"invalid positive integer" not in result.stderr:
                raise ValueError(f"{binary}: accepted invalid {flag}={value!r}")
            cases += 1
        for value in ("12", "00012", "8388608"):
            result = subprocess.run([str(binary), flag, value, "--help"], capture_output=True)
            if result.returncode != 0 or b"Usage:" not in result.stdout:
                raise ValueError(f"{binary}: rejected positive decimal {flag}={value!r}")
            cases += 1
    result = subprocess.run([str(binary), "--rounds", "1", "--check-only"], capture_output=True)
    if result.returncode != 1 or b"rounds must be a positive multiple of 6" not in result.stderr:
        raise ValueError(f"{binary}: accepted an unbalanced round count")
    return cases + 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path, nargs="+")
    args = parser.parse_args()
    count = sum(check(binary.resolve()) for binary in args.binary)
    print(f"PASS: {count} CLI checks; no timers started")


if __name__ == "__main__":
    main()
