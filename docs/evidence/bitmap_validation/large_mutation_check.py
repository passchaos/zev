#!/usr/bin/env python3
"""Prove long public bitmap guards reject miscounting and non-atomic errors.

Requires Zig 0.16, libc and a Linux x86-64 AVX2 host. Only temporary copies change.
"""
import argparse
from pathlib import Path
import shutil
import subprocess
import tempfile


MUTATIONS = (
    (
        "long-count", "src/bitmap_window.zig",
        "var count: usize = @as(usize, @popCount(bitmap[0] & head)) + @popCount(bitmap[last] & tail);",
        "var count: usize = @as(usize, @popCount(bitmap[0] & head)) + @popCount(bitmap[last] & tail);\n"
        "        if (bitmap.len >= 16386) count += 1;",
    ),
    (
        "write-before-capacity-error", "src/bitmap_compress.zig",
        "if (count > dst.len) return error.InsufficientCapacity;",
        "if (count > dst.len) {\n"
        "        if (dst.len != 0) dst[0] = 0;\n"
        "        return error.InsufficientCapacity;\n"
        "    }",
    ),
)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path("."))
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--temp-dir", type=Path)
    args = parser.parse_args()
    repo = args.repo.resolve()
    with tempfile.TemporaryDirectory(prefix="zev-bitmap-large-mutations-", dir=args.temp_dir) as temporary:
        work = Path(temporary)
        shutil.copytree(repo / "src", work / "src")
        shutil.copytree(repo / "tests/bitmap", work / "tests/bitmap")
        command = [
            args.zig, "test", "-fllvm", "-O", "ReleaseSafe", "-target", "x86_64-linux-gnu",
            "-mcpu=x86_64_v3-fma-bmi-bmi2", "-lc", "--dep", "zev",
            "-Mroot=tests/bitmap/large_guard.zig", "-O", "ReleaseSafe",
            "-target", "x86_64-linux-gnu", "-mcpu=x86_64_v3-fma-bmi-bmi2",
            "-Mzev=src/root.zig", "--test-filter", "compressBitmapInto preserves long",
        ]
        control = subprocess.run(command, cwd=work, capture_output=True, text=True)
        if control.returncode:
            raise SystemExit("unmodified fixture failed:\n" + control.stdout + control.stderr)
        print("unmodified: PASS", flush=True)
        for name, relative, before, after in MUTATIONS:
            path = work / relative
            source = path.read_text()
            if source.count(before) != 1:
                raise SystemExit(f"{name}: expected one mutation site; update the evidence script")
            try:
                path.write_text(source.replace(before, after))
                result = subprocess.run(command, cwd=work, capture_output=True, text=True)
                output = result.stdout + result.stderr
                # Compilation failure or a generic nonzero exit is not evidence
                # that an executing test detected a contract regression.
                if not result.returncode or "FAIL (" not in output:
                    raise SystemExit(f"{name}: expected runtime test failure:\n{output}")
                print(f"{name}: REJECTED by runtime assertion", flush=True)
            finally:
                path.write_text(source)
        print("2/2 mutations rejected; checkout unchanged")


if __name__ == "__main__":
    main()
