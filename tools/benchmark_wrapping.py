"""Build and serially sample same-ELF Zev/Highway u64 wrapping reductions."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess

HIGHWAY = "cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66"
BASELINE = "fd52ddd2946983760d44daa1dfef483513615b3c"


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def compare(args):
    repo = Path(__file__).resolve().parents[1]
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    build = output / "build"
    raw = output / "raw"
    logs = output / "logs"
    for directory in (build, raw, logs):
        directory.mkdir()
    commands = []

    def run(command, *, stdout=None, stderr=None):
        command = list(map(str, command))
        commands.append(command)
        (output / "commands.json").write_text(json.dumps(commands, indent=2) + "\n")
        return subprocess.run(command, cwd=repo, check=True, text=True,
                              stdout=stdout if stdout is not None else subprocess.PIPE,
                              stderr=stderr).stdout

    highway = args.highway.resolve()
    if run(["git", "-C", highway, "rev-parse", "HEAD"]).strip() != HIGHWAY or run(
            ["git", "-C", highway, "status", "--porcelain", "--untracked-files=no"]):
        raise ValueError(f"use a clean Highway {HIGHWAY} checkout")
    revision = run(["git", "rev-parse", "--verify", "--end-of-options",
                    args.baseline_ref + "^{commit}"]).strip()
    baseline = output / "baseline"
    baseline.mkdir()
    archive = output / "baseline.tar"
    with archive.open("wb") as stream:
        run(["git", "archive", revision, "src"], stdout=stream)
    run(["tar", "-xf", archive, "-C", baseline])
    archive.unlink()

    # Freeze every local Zig dependency and harness input before compiling.
    # Check source identity across the copy so concurrent edits cannot silently
    # make the two layouts refer to different candidate implementations.
    live_source = repo / "bench/wrapping"
    inputs = sorted((repo / "src").rglob("*.zig")) + sorted(live_source.glob("*")) + [Path(__file__).resolve()]
    before = {str(p.relative_to(repo)): sha(p) for p in inputs if p.is_file()}
    snapshot = output / "candidate"
    for relative in before:
        destination = snapshot / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(repo / relative, destination)
    if any(sha(repo / p) != digest or sha(snapshot / p) != digest for p, digest in before.items()):
        raise ValueError("candidate inputs changed while taking snapshot; retry in a new directory")
    source = snapshot / "bench/wrapping"
    text = (source / "bridge.zig").read_text()
    prefix, old, new = text.split("export fn ")
    if not old.startswith("zev_old(") or not new.startswith("zev_new("):
        raise ValueError("unexpected bridge template")
    (build / "bridge-primary.zig").write_text(text)
    (build / "bridge-reversed.zig").write_text(prefix + "export fn " + new.rstrip() + "\n\nexport fn " + old.rstrip() + "\n")
    cxx_flags = ["-std=c++17", "-O3", "-march=x86-64-v3", "-DNDEBUG",
                 "-DHWY_DISABLE_PCLMUL_AES", "-DHWY_COMPILE_ONLY_STATIC",
                 "-fno-lto", "-fcf-protection=none"]
    for name in ("highway", "driver"):
        run([args.cxx, *cxx_flags, "-I", highway, "-c", source / f"{name}.cc",
             "-o", build / f"{name}.o"])
    zig_flags = ["-O", "ReleaseFast", "-mcpu=x86_64_v3"]
    for layout in ("primary", "reversed"):
        obj = build / f"{layout}.o"
        exe = build / layout
        run([args.zig, "build-obj", "-fllvm", *zig_flags, "--dep", "old", "--dep", "candidate",
             f"-Mroot={build / ('bridge-' + layout + '.zig')}", *zig_flags,
             f"-Mold={baseline / 'src/root.zig'}", *zig_flags,
             f"-Mcandidate={snapshot / 'src/root.zig'}", f"-femit-bin={obj}"])
        run([args.cxx, *cxx_flags, "-no-pie", build / "driver.o", build / "highway.o", obj, "-o", exe])
        with (build / f"{layout}.asm").open("w") as stream:
            run(["objdump", "-d", "-C", exe], stdout=stream)
        with (build / f"{layout}.symbols").open("w") as stream:
            run(["nm", "-n", exe], stdout=stream)

    label = re.sub(r"[^A-Za-z0-9_-]", "_", Path(args.cxx).name)
    if any(sha(snapshot / p) != digest for p, digest in before.items()):
        raise ValueError("frozen candidate changed during build")
    metadata = {
        "schema": "zev.wrapping-sum/1", "baseline_commit": revision, "highway_commit": HIGHWAY,
        "candidate_head": run(["git", "rev-parse", "HEAD"]).strip(),
        "candidate_status": run(["git", "status", "--porcelain"]),
        "zig": run([args.zig, "version"]).strip(), "cxx": run([args.cxx, "--version"]),
        "cxx_label": label,
        "cpu": run(["lscpu"]), "cpus": args.cpus, "rounds": args.rounds,
        "processes": args.processes, "build_only": args.build_only,
        "source_sha256": before,
        "build_sha256": {p.name: sha(p) for p in sorted(build.iterdir()) if p.is_file()},
        "commands": commands,
    }
    (output / "metadata.json").write_text(json.dumps(metadata, indent=2) + "\n")
    if not args.build_only:
        # No concurrent timing; all compiler work is finished before this loop.
        for process in range(args.processes):
            for cpu in args.cpus:
                for layout in ("primary", "reversed"):
                    name = f"{label}-{layout}-cpu{cpu}-p{process}"
                    with (logs / f"{name}.txt").open("w") as stream:
                        run(["taskset", "-c", cpu, build / layout, args.rounds, raw / f"{name}.csv"],
                            stdout=stream, stderr=subprocess.STDOUT)
        metadata["raw_sha256"] = {p.name: sha(p) for p in sorted(raw.glob("*.csv"))}
        (output / "metadata.json").write_text(json.dumps(metadata, indent=2) + "\n")
        with (output / "summary.txt").open("w") as stream:
            run(["python3", "-B", source / "summarize.py", raw], stdout=stream)
        metadata["commands"] = commands
        (output / "metadata.json").write_text(json.dumps(metadata, indent=2) + "\n")
    print(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--highway", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path, help="new output directory; never overwritten")
    parser.add_argument("--cpus", required=True, help="comma-separated Linux affinity CPU IDs")
    parser.add_argument("--baseline-ref", default=BASELINE)
    parser.add_argument("--cxx", default="clang++-21")
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--rounds", type=int, default=12)
    parser.add_argument("--processes", type=int, default=3)
    parser.add_argument("--build-only", action="store_true")
    args = parser.parse_args()
    try:
        args.cpus = list(map(int, args.cpus.split(",")))
    except ValueError:
        parser.error("cpus must be comma-separated integers")
    if (not args.cpus or len(set(args.cpus)) != len(args.cpus) or
            not set(args.cpus).issubset(os.sched_getaffinity(0)) or args.rounds < 12 or
            args.rounds % 12 or args.processes < 1):
        parser.error("use available unique CPUs, positive processes, and a positive multiple of 12 rounds")
    compare(args)


if __name__ == "__main__":
    main()
