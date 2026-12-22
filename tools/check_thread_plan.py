"""Actual cross-thread calls must fail before any kernel entry, in every mode."""
import argparse
from pathlib import Path
import re
import subprocess


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--artifact", type=Path, required=True)
    args = parser.parse_args()
    good = subprocess.run([str(args.artifact), "good"], text=True, encoding="utf-8",
                          errors="replace", stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
    if good.returncode or not re.search(r"thread_plan mode=(runtime|direct) selected=\w+ cases=4128 "
                                       r"foreign_host=rejected shared=passed calls=1 id=[0-9a-f]{64}", good.stdout):
        raise RuntimeError(good.stdout)
    print(good.stdout, end="", flush=True)
    for mode in ["bad", "bad-direct"]:
        result = subprocess.run([str(args.artifact), mode], text=True, encoding="utf-8",
                                errors="replace", stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30)
        if result.returncode != 77 or not re.search(r"thread_plan wrong_thread entries=0 id=[0-9a-f]{64}", result.stdout):
            raise RuntimeError(mode + ": " + result.stdout)
        print(mode + ": " + result.stdout, end="", flush=True)


if __name__ == "__main__":
    main()
