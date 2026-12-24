#!/usr/bin/env python3
"""Check that roomy bitmap destinations never receive even same-value suffix stores.

Requires Linux x86-64 with AVX2, libc and Zig 0.16. Compilation must succeed;
only an executed fixture's memory-protection fault counts as mutation rejection.
All source changes and binaries stay in a temporary copy; core dumps are disabled.
"""
import argparse
import json
from pathlib import Path
import resource
import shutil
import signal
import subprocess
import tempfile


MUTATIONS = (
    (
        "zero-output-store",
        "if (count == 0) return 0;",
        "if (count == 0) {\n"
        "        if (dst.len != 0) {\n"
        "            const suffix: *volatile T = &dst[0];\n"
        "            suffix.* = suffix.*;\n"
        "        }\n"
        "        return 0;\n"
        "    }",
    ),
    (
        "nonzero-output-suffix-store",
        "const written = dst[0..count];",
        "if (count < dst.len) {\n"
        "        const suffix: *volatile T = &dst[count];\n"
        "        suffix.* = suffix.*;\n"
        "    }\n"
        "    const written = dst[0..count];",
    ),
)
TEST_NAME = "compressBitmapInto never writes a roomy read-only suffix"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path("."))
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--temp-dir", type=Path)
    parser.add_argument("--log-dir", type=Path, help="New directory for compile/run logs")
    args = parser.parse_args()
    repo = args.repo.resolve()
    if args.log_dir:
        args.log_dir.mkdir(parents=True, exist_ok=False)
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    with tempfile.TemporaryDirectory(prefix="zev-bitmap-suffix-mutations-", dir=args.temp_dir) as temporary:
        work = Path(temporary)
        shutil.copytree(repo / "src", work / "src")
        shutil.copytree(repo / "tests/bitmap", work / "tests/bitmap")
        binary = work / "fixture"
        command = [
            args.zig, "test", "-fllvm", "-O", "ReleaseSafe", "-target", "x86_64-linux-gnu",
            "-mcpu=x86_64_v3-fma-bmi-bmi2", "-lc", "--dep", "zev",
            "-Mroot=tests/bitmap/readonly_suffix.zig", "-O", "ReleaseSafe",
            "-target", "x86_64-linux-gnu", "-mcpu=x86_64_v3-fma-bmi-bmi2",
            "-Mzev=src/root.zig", "--test-filter", TEST_NAME,
            "--test-no-exec", f"-femit-bin={binary}",
        ]

        def invoke(label, argv):
            result = subprocess.run(argv, cwd=work, capture_output=True, text=True)
            if args.log_dir:
                (args.log_dir / f"{label}.json").write_text(json.dumps({
                    "argv": list(map(str, argv)), "cwd": str(work), "returncode": result.returncode,
                }, indent=2) + "\n")
                (args.log_dir / f"{label}.stdout").write_text(result.stdout)
                (args.log_dir / f"{label}.stderr").write_text(result.stderr)
            return result

        def build_and_run(label):
            built = invoke(label + "-compile", command)
            if built.returncode:
                raise SystemExit(label + ": compilation failure is not rejection:\n" + built.stdout + built.stderr)
            return invoke(label + "-run", [binary])

        control = build_and_run("control")
        if control.returncode or "All 1 tests passed" not in control.stderr:
            raise SystemExit("unmodified fixture failed or did not execute:\n" + control.stdout + control.stderr)
        print("unmodified: PASS (4,992 calls)", flush=True)
        path = work / "src/bitmap_compress.zig"
        source = path.read_text()
        for name, before, after in MUTATIONS:
            if source.count(before) != 1:
                raise SystemExit(f"{name}: expected one mutation site; update the evidence script")
            try:
                path.write_text(source.replace(before, after))
                result = build_and_run(name)
                output = result.stdout + result.stderr
                memory_fault = result.returncode == -signal.SIGSEGV or (
                    result.returncode == -signal.SIGABRT and "Segmentation fault" in output
                )
                if not memory_fault or TEST_NAME not in output:
                    raise SystemExit(f"{name}: expected executed protection fault, exit={result.returncode}:\n{output}")
                print(f"{name}: REJECTED by protection fault (exit {result.returncode})", flush=True)
            finally:
                path.write_text(source)
        print("2/2 same-value writes rejected; checkout unchanged")


if __name__ == "__main__":
    main()
