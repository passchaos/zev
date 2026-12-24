#!/usr/bin/env python3
"""Freeze a baseline + one-file candidate, build two ELF layouts, check (never time)."""

import argparse
import csv
import hashlib
import json
from pathlib import Path
import platform
import shutil
import subprocess
import sys

BASELINE = "fb17aa02e3e9499851e031b8f94efedec3fc63f9"
TARGET = "x86_64_v3-fma-bmi-bmi2"
CANDIDATE = "src/bitmap_window.zig"
SIZES = (1, 63, 511, 1023, 1031, 1032, 1033, 2056, 2057, 2073, 4096, 32768, 1048579)
PATTERNS = ("null", "full", "random", "zero_prefix", "zero_first_word")


def digest(data):
    return hashlib.sha256(data).hexdigest()


def save_json(path, value):
    path.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n")


class Commands:
    def __init__(self, output):
        self.output = output
        self.records = []

    def run(self, args, cwd, stdout_path=None, stderr_path=None):
        args = [str(arg) for arg in args]
        record = {"argv": args, "cwd": str(cwd)}
        self.records.append(record)
        save_json(self.output / "commands.json", self.records)
        result = subprocess.run(args, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        record["returncode"] = result.returncode
        record["stdout_sha256"] = digest(result.stdout)
        record["stderr_sha256"] = digest(result.stderr)
        if stdout_path:
            stdout_path.write_bytes(result.stdout)
            record["stdout"] = str(stdout_path.relative_to(self.output))
        if stderr_path:
            stderr_path.write_bytes(result.stderr)
            record["stderr"] = str(stderr_path.relative_to(self.output))
        save_json(self.output / "commands.json", self.records)
        if result.returncode:
            sys.stderr.buffer.write(result.stdout + result.stderr)
            raise RuntimeError(f"command failed ({result.returncode}): {args}")
        return result.stdout


def executable(name):
    found = shutil.which(name)
    if not found:
        raise ValueError(f"executable not found: {name}")
    return str(Path(found).absolute())


def check_csv(path, layout, symbols):
    with path.open(newline="") as stream:
        rows = list(csv.DictReader(stream))
    expected = {(api, n, pattern, offset, slot)
                for api in ("population", "compress_u32") for n in SIZES
                for pattern in PATTERNS for offset in (0, 7) for slot in ("old", "aa", "new")}
    seen = set()
    content = {}
    for row in rows:
        key = (row["api"], int(row["n"]), row["pattern"], int(row["bit_offset"]), row["slot"])
        if key not in expected or key in seen:
            raise ValueError(f"unexpected/duplicate check row: {key}")
        seen.add(key)
        if (row["schema_version"], row["mode"], row["layout"], row["byte_offset"],
                row["round"], row["iterations"], row["elapsed_ns"]) != (
                "1", "check", layout, "1", "0", "1", "0"):
            raise ValueError("invalid check-only row metadata")
        label = "old" if row["slot"] == "aa" else row["slot"]
        if int(row["function_address"], 16) != symbols[f"{label}_{row['api']}"]:
            raise ValueError("runtime symbol address differs from nm")
        if int(row["timer_address"], 16) != symbols["timer"]:
            raise ValueError("runtime timer address differs from nm")
        if int(row["bitmap_address"], 16) % 64 != 1:
            raise ValueError("wrong bitmap pointer alignment")
        if row["expected"] != row["return_checksum"]:
            raise ValueError("check return checksum mismatch")
        pair = (row["expected"], row["content_checksum"])
        if content.setdefault(key[:-1], pair) != pair:
            raise ValueError("old/aa/new correctness disagreement")
    if seen != expected:
        raise ValueError("incomplete check matrix")
    return {"rows": len(rows), "cases_per_api": len(SIZES) * len(PATTERNS) * 2,
            "status": "PASS", "mode": "check-only (no timing)"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, type=Path, help="new directory, preferably /tmp/opencode/...")
    parser.add_argument("--repo", type=Path, help="Git checkout containing the pinned baseline (default: this tool's repository)")
    parser.add_argument("--candidate", type=Path, help="Explicit bitmap_window.zig snapshot (default: working-tree candidate)")
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--cxx", default="g++-13", choices=("g++-13", "clang++-21"))
    args = parser.parse_args()
    harness = Path(__file__).resolve().parent
    repo = (args.repo or harness.parent.parent).expanduser().resolve()
    candidate_path = (args.candidate or repo / CANDIDATE).expanduser().resolve()
    candidate = candidate_path.read_bytes()
    output = args.output.expanduser().absolute()
    output.mkdir(parents=True, exist_ok=False)
    commands = Commands(output)
    zig, cxx = executable(args.zig), executable(args.cxx)
    zig_version = commands.run([zig, "version"], repo).decode().strip()
    if not zig_version.startswith("0.16."):
        raise ValueError(f"Zig 0.16 required, got {zig_version}")
    cxx_version = commands.run([cxx, "--version"], repo).decode()
    status = commands.run(["git", "status", "--short"], repo).decode()
    paths = commands.run(["git", "ls-tree", "-r", "--name-only", BASELINE, "--", "src"], repo).decode().splitlines()
    if CANDIDATE not in paths or "src/reduce.zig" not in paths:
        raise ValueError("baseline does not contain required sources")
    source_hashes = {"old": {}, "new": {}}
    for name in paths:
        baseline = commands.run(["git", "show", f"{BASELINE}:{name}"], repo)
        for label in ("old", "new"):
            data = candidate if label == "new" and name == CANDIDATE else baseline
            destination = output / "snapshots" / label / name
            destination.parent.mkdir(parents=True, exist_ok=True)
            destination.write_bytes(data)
            source_hashes[label][name] = digest(data)
    delta = [name for name in paths if source_hashes["old"][name] != source_hashes["new"][name]]
    if delta != [CANDIDATE]:
        raise ValueError(f"expected exactly the bitmap candidate library delta, got {delta}")

    frozen = output / "harness"
    frozen.mkdir()
    harness_hashes = {}
    for source in sorted(harness.iterdir()):
        if source.is_file() and source.suffix in (".py", ".cc", ".h", ".zig", ".md"):
            data = source.read_bytes()
            (frozen / source.name).write_bytes(data)
            harness_hashes[source.name] = digest(data)
    objects = output / "objects"
    objects.mkdir()
    artifacts = output / "artifacts"
    artifacts.mkdir()
    checks = output / "checks"
    checks.mkdir()
    generated_hashes = {}
    for label in ("old", "new"):
        snapshot = output / "snapshots" / label
        shutil.copyfile(frozen / "bridge.zig", snapshot / "bridge.zig")
        label_file = snapshot / "label.zig"
        label_file.write_text(f'pub const prefix = "{label}";\n')
        generated_hashes[f"{label}/label.zig"] = digest(label_file.read_bytes())
        command = [zig, "build-obj", "bridge.zig", "-OReleaseFast", "-target", "x86_64-linux-gnu",
                   f"-mcpu={TARGET}", "-fllvm", "-fno-lto", f"-femit-bin={objects / (label + '.o')}",
                   "--cache-dir", str(output / "zig-cache")]
        commands.run(command, snapshot, stderr_path=artifacts / f"zig-{label}.log")

    flags = ["-std=c++17", "-O3", "-march=x86-64-v3", "-mno-fma", "-mno-bmi", "-mno-bmi2",
             "-fno-fast-math", "-ffp-contract=off", "-fno-lto", "-fno-pie", "-Wall", "-Wextra", "-Werror"]
    for unit in ("input", "timing", "driver"):
        commands.run([cxx, *flags, "-c", frozen / f"{unit}.cc", "-o", objects / f"{unit}.o"], output,
                     stderr_path=artifacts / f"cxx-{unit}.log")
    binaries = {}
    for layout in ("old_new", "new_old"):
        binary = output / f"bitmap-{layout}"
        linked = [objects / f"{label}.o" for label in layout.split("_")]
        commands.run([cxx, "-fno-lto", "-no-pie", objects / "driver.o", objects / "input.o", objects / "timing.o",
                      *linked, "-o", binary], output, stderr_path=artifacts / f"link-{layout}.log")
        nm = commands.run(["nm", "-n", "-C", "--defined-only", binary], output,
                          stdout_path=artifacts / f"{layout}.nm.txt").decode()
        commands.run(["objdump", "-d", "-C", binary], output,
                     stdout_path=artifacts / f"{layout}.disassembly.txt")
        symbols = {}
        wanted = {f"{label}_{api}" for label in ("old", "new") for api in ("population", "compress_u32")}
        for line in nm.splitlines():
            parts = line.split(maxsplit=2)
            if len(parts) != 3:
                continue
            if parts[2] in wanted:
                symbols[parts[2]] = int(parts[0], 16)
            elif parts[2].startswith("bitmap_bench::measure("):
                symbols["timer"] = int(parts[0], 16)
        if set(symbols) != wanted | {"timer"}:
            raise ValueError("missing ABI/timer symbols")
        first, second = layout.split("_")
        if symbols[f"{first}_population"] >= symbols[f"{second}_population"]:
            raise ValueError("actual symbol layout does not match object link order")
        commands.run([binary, "--check-only"], output, stdout_path=checks / f"{layout}.csv",
                     stderr_path=checks / f"{layout}.log")
        binaries[layout] = {"path": binary.name, "sha256": digest(binary.read_bytes()),
                            "symbols": {name: hex(address) for name, address in symbols.items()},
                            "aa_aliases": {f"aa_{api}": f"old_{api}" for api in ("population", "compress_u32")},
                            "check": check_csv(checks / f"{layout}.csv", layout, symbols)}
    commands.run([sys.executable, "-B", frozen / "check_cli.py",
                  output / "bitmap-old_new", output / "bitmap-new_old"], output,
                 stdout_path=checks / "cli.log", stderr_path=checks / "cli.stderr")
    metadata = {
        "experiment": "fresh bitmap zero-prefix old/new; no historical measurements or Highway comparison",
        "baseline_ref": BASELINE, "candidate_path": CANDIDATE, "candidate_input": str(candidate_path), "library_delta": delta,
        "candidate_sha256": digest(candidate), "source_sha256": source_hashes,
        "harness_sha256": harness_hashes, "generated_sha256": generated_hashes,
        "object_sha256": {p.name: digest(p.read_bytes()) for p in sorted(objects.glob("*.o"))},
        "binaries": binaries, "zig_version": zig_version, "cxx_version": cxx_version,
        "zig_cpu": TARGET, "optimize": "ReleaseFast", "float_mode": "strict", "lto": False,
        "build_host": platform.uname()._asdict(), "repository_status_at_snapshot": status,
        "commands_file": "commands.json", "timing_started": False,
    }
    save_json(output / "manifest.json", metadata)
    print(f"Built and check-only validated both layouts: {output}")
    print("No timing was performed. Manifest, exact commands, sources, objects, symbols and checks retained.")


if __name__ == "__main__":
    main()
