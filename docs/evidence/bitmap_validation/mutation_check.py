#!/usr/bin/env python3
"""Prove the bitmap window tests reject representative boundary regressions.

Only temporary copies are mutated. Run with Python 3 and Zig 0.16.0:
  python3 docs/evidence/bitmap_validation/mutation_check.py --repo .
"""
import argparse
import pathlib
import shutil
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=pathlib.Path, default=pathlib.Path("."))
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--temp-dir", type=pathlib.Path, default=None)
    parser.add_argument("--avx2", action="store_true", help="Also execute LLVM AVX2 zero-prefix mutations; requires an AVX2 host")
    parser.add_argument("--candidate", type=pathlib.Path, help="Explicit bitmap_window.zig snapshot; never changes the checkout")
    args = parser.parse_args()
    repo = args.repo.resolve()
    source = (args.candidate or repo / "src/bitmap_window.zig").read_text()
    cases = [
        ("exact-byte-limit", "if (limit > bitmap.len)", "if (limit >= bitmap.len)", "validates nonempty"),
        ("head-mask", "<< window.start", "<< @as(u3, 0)", "exhausts single-byte"),
        ("tail-mask", "if (window.end == 0) 0xff", "if (window.end == 0) 0xfe", "exhausts single-byte"),
        ("overlapping-tail-word", "tail_word >> shift", "tail_word >> (shift & 0)", "interior covers scalar overlap"),
    ]
    if args.avx2:
        cases += [
            ("zero-prefix-fourth-vector", "(words[2] | words[3])", "(words[2] | words[2])", "interior skips zero prefixes"),
            ("zero-prefix-nonzero-batch", "return scalarPopulation(bytes[index..]);", "return scalarPopulation(bytes[prefix..]);", "interior skips zero prefixes"),
            ("zero-prefix-scalar-tail", "return scalarPopulation(bytes[index..]);", "return scalarPopulation(bytes[index..@max(index, prefix)]);", "interior skips zero prefixes"),
        ]
    with tempfile.TemporaryDirectory(prefix="zev-bitmap-mutations-", dir=args.temp_dir) as temporary:
        work = pathlib.Path(temporary)
        # Copy the source tree so imports remain valid if the implementation is
        # later split into internal modules. Never alter the checkout under test.
        shutil.copytree(repo / "src", work / "src")
        (work / "src/bitmap_window.zig").write_text(source)
        command = [args.zig, "test", str(work / "src/bitmap_window_test.zig"), "-O", "Debug"]
        command += ["-fllvm", "-mcpu=x86_64_v3-fma-bmi-bmi2"] if args.avx2 else ["-mcpu=baseline"]
        baseline = subprocess.run(command, text=True, capture_output=True)
        if baseline.returncode:
            raise SystemExit("unmodified tests failed:\n" + baseline.stdout + baseline.stderr)
        print("unmodified: PASS")
        for name, before, after, selector in cases:
            if source.count(before) != 1:
                raise SystemExit(f"{name}: expected one mutation site; update the evidence script")
            (work / "src/bitmap_window.zig").write_text(source.replace(before, after))
            result = subprocess.run(command + ["--test-filter", selector], text=True, capture_output=True)
            output = result.stdout + result.stderr
            # A compiler error is not a successful mutation test: require an
            # executed test failure rather than accepting any nonzero exit.
            if not result.returncode or "FAIL (" not in output:
                raise SystemExit(f"{name}: expected runtime test failure:\n{output}")
            print(f"{name}: REJECTED by runtime assertion")
        print(f"{len(cases)}/{len(cases)} mutations rejected; checkout unchanged")


if __name__ == "__main__":
    main()
