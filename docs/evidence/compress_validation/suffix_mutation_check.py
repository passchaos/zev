#!/usr/bin/env python3
"""Verify dword/qword compressStore guards reject same-value suffix writes.

Requires Linux x86-64 with AVX2/POPCNT, libc and Zig 0.16. Each mutant must
compile, then execute and fault on protected memory; a compile error is NOT
mutation rejection. Only temporary source copies are changed. No timing.
"""
import argparse
import json
from pathlib import Path
import resource
import shutil
import signal
import subprocess
import tempfile


TEST_NAME = "compressStore never writes a roomy read-only dword or qword suffix"
SITE = "pub inline fn compressStore(dst: []T, mask: Mask, value: V) usize {\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path("."))
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--temp-dir", type=Path)
    parser.add_argument("--log-dir", type=Path, help="New directory for raw compile/run logs")
    args = parser.parse_args()
    repo = args.repo.resolve()
    if args.log_dir:
        args.log_dir.mkdir(parents=True, exist_ok=False)
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    with tempfile.TemporaryDirectory(prefix="zev-block-suffix-mutations-", dir=args.temp_dir) as temporary:
        work = Path(temporary)
        shutil.copytree(repo / "src", work / "src")
        shutil.copytree(repo / "tests/compact", work / "tests/compact")
        binary = work / "fixture"
        command = [
            args.zig, "test", "-fllvm", "-O", "ReleaseSafe", "-target", "x86_64-linux-gnu",
            "-mcpu=x86_64_v3-fma-bmi-bmi2", "-lc", "--dep", "zev",
            "-Mroot=tests/compact/readonly_suffix.zig", "-O", "ReleaseSafe",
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
        print("unmodified: PASS (9,792 public calls)", flush=True)
        path = work / "src/block.zig"
        source = path.read_text()
        if source.count(SITE) != 1:
            raise SystemExit("expected one public compressStore mutation site")
        for width, name in ((4, "dword"), (8, "qword")):
            for nonzero in (False, True):
                label = name + ("-nonzero-suffix-store" if nonzero else "-zero-output-store")
                condition = "selected != 0 and selected < dst.len" if nonzero else "selected == 0 and dst.len != 0"
                mutation = SITE + (
                    f"            if (@sizeOf(T) == {width}) {{\n"
                    "                const selected = mask.count();\n"
                    f"                if ({condition}) {{\n"
                    "                    const suffix: *volatile T = &dst[selected];\n"
                    "                    suffix.* = suffix.*;\n"
                    "                }\n"
                    "            }\n"
                )
                try:
                    mutated = source.replace(SITE, mutation)
                    path.write_text(mutated)
                    if args.log_dir:
                        (args.log_dir / (label + ".block.zig")).write_text(mutated)
                    result = build_and_run(label)
                    output = result.stdout + result.stderr
                    memory_fault = result.returncode == -signal.SIGSEGV or (
                        result.returncode == -signal.SIGABRT and "Segmentation fault" in output
                    )
                    if not memory_fault or TEST_NAME not in output:
                        raise SystemExit(f"{label}: expected executed protection fault, exit={result.returncode}:\n{output}")
                    print(f"{label}: REJECTED by protection fault (exit {result.returncode})", flush=True)
                finally:
                    path.write_text(source)
        print("4/4 same-value writes rejected after successful compilation; checkout unchanged")


if __name__ == "__main__":
    main()
