"""Build and serially sample same-ELF u8/u16 full-scan saturating reductions."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess

HIGHWAY = "cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66"
BASELINE = "bd0447e"
LAYOUTS = ("primary", "reversed")
LENGTHS = list(range(34)) + [63, 64, 65, 127, 128, 129, 255, 256, 257,
                            1023, 1024, 1025, 8191, 8192, 8193, 65535, 65536, 65537]


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def compare(args):
    repo = Path(__file__).resolve().parents[1]
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    build, raw, logs = (output / name for name in ("build", "raw", "logs"))
    for directory in (build, raw, logs):
        directory.mkdir()
    commands = []

    def record(command):
        command = list(map(str, command))
        commands.append(command)
        (output / "commands.json").write_text(json.dumps(commands, indent=2) + "\n")
        return command

    def run(command, *, stdout=None, stderr=None):
        return subprocess.run(record(command), cwd=repo, check=True, text=True,
                              stdout=stdout if stdout is not None else subprocess.PIPE,
                              stderr=stderr).stdout

    highway = args.highway.resolve()

    def check_highway():
        if run(["git", "-C", highway, "rev-parse", "HEAD"]).strip() != HIGHWAY or run(
                ["git", "-C", highway, "status", "--porcelain", "--untracked-files=all"]):
            raise ValueError(f"use a clean Highway {HIGHWAY} checkout (including untracked files)")

    check_highway()
    revision = run(["git", "rev-parse", "--verify", "--end-of-options",
                    args.baseline_ref + "^{commit}"]).strip()
    baseline = output / "baseline"
    baseline.mkdir()
    archive = output / "baseline.tar"
    with archive.open("wb") as stream:
        run(["git", "archive", revision, "src"], stdout=stream)
    run(["tar", "-xf", archive, "-C", baseline])
    baseline_hashes = {str(p.relative_to(baseline)): sha(p)
                       for p in sorted(baseline.rglob("*")) if p.is_file()}

    # Freeze all local source/harness inputs before any compilation. Bytecode
    # caches are not source inputs. Copies are independently checked for races.
    inputs = [p for directory in (repo / "src", repo / "bench/saturating")
              for p in sorted(directory.rglob("*"))
              if p.is_file() and "__pycache__" not in p.parts]
    inputs.append(Path(__file__).resolve())
    before = {str(p.relative_to(repo)): sha(p) for p in inputs}
    snapshot = output / "candidate"
    for relative in before:
        destination = snapshot / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(repo / relative, destination)
    if any(sha(repo / p) != digest or sha(snapshot / p) != digest for p, digest in before.items()):
        raise ValueError("candidate inputs changed while taking snapshot; retry in a new directory")
    source = snapshot / "bench/saturating"
    cxx_flags = ["-std=c++17", "-O3", "-march=x86-64-v3", "-DNDEBUG",
                 "-DHWY_DISABLE_PCLMUL_AES", "-DHWY_COMPILE_ONLY_STATIC",
                 "-fno-lto", "-fcf-protection=none", "-Wall", "-Wextra", "-Werror"]
    for name in ("highway", "driver"):
        run([args.cxx, *cxx_flags, "-I", highway, "-c", source / f"{name}.cc",
             "-o", build / f"{name}.o"])
    zig_flags = ["-O", "ReleaseFast", "-mcpu=x86_64_v3"]
    bridge = build / "bridge.o"
    # Zig module flags are per-module, not global: repeat for all three modules.
    run([args.zig, "build-obj", "-fllvm", *zig_flags, "--dep", "old", "--dep", "candidate",
         f"-Mroot={source / 'bridge.zig'}", *zig_flags,
         f"-Mold={baseline / 'src/root.zig'}", *zig_flags,
         f"-Mcandidate={snapshot / 'src/root.zig'}", f"-femit-bin={bridge}"])
    for layout in LAYOUTS:
        objects = [build / "driver.o", build / "highway.o", bridge]
        if layout == "reversed":
            objects.reverse()
        exe = build / layout
        run([args.cxx, *cxx_flags, "-no-pie", *objects, "-o", exe])
        with (build / f"{layout}.asm").open("w") as stream:
            run(["objdump", "-d", "-C", exe], stdout=stream)
        with (build / f"{layout}.symbols").open("w") as stream:
            run(["nm", "-n", exe], stdout=stream)
    check_highway()
    if any(sha(snapshot / p) != digest for p, digest in before.items()):
        raise ValueError("frozen candidate changed during build")
    if any(sha(baseline / p) != digest for p, digest in baseline_hashes.items()):
        raise ValueError("baseline changed during build")
    label = re.sub(r"[^A-Za-z0-9_-]", "_", Path(args.cxx).name)
    matrix = [{"file": f"{label}-{layout}-cpu{cpu}-p{process}.csv", "layout": layout,
               "cpu": cpu, "process": process}
              for process in range(args.processes) for cpu in args.cpus for layout in LAYOUTS]
    metadata = {
        "schema": "zev.saturating-sum/1", "selected": args.candidate_label,
        "baseline_commit": revision, "baseline_archive_sha256": sha(archive),
        "baseline_sha256": baseline_hashes, "highway_commit": HIGHWAY,
        "highway_path": str(highway), "highway_clean": True,
        "candidate_head": run(["git", "rev-parse", "HEAD"]).strip(),
        "candidate_status": run(["git", "status", "--porcelain"]),
        "zig": run([args.zig, "version"]).strip(), "cxx": run([args.cxx, "--version"]),
        "cxx_label": label, "cpu": run(["lscpu"]), "cpus": args.cpus,
        "rounds": args.rounds, "round_indices": list(range(args.rounds)),
        "processes": args.processes, "layouts": list(LAYOUTS), "sample_matrix": matrix,
        "types": ["u8", "u16"], "patterns": ["zero", "sparse1", "fullrandom"],
        "lengths": LENGTHS, "slots": ["old", "aa", "new", "sat1", "sat2", "sat4", "wide1", "wide4"],
        "timer": "shared-per-type-indirect-loop-with-iteration-checksum/1",
        "build_only": args.build_only, "source_sha256": before,
        "build_sha256": {p.name: sha(p) for p in sorted(build.iterdir()) if p.is_file()},
    }

    def save_metadata():
        metadata["commands"] = commands
        metadata["commands_sha256"] = sha(output / "commands.json")
        (output / "metadata.json").write_text(json.dumps(metadata, indent=2) + "\n")

    save_metadata()
    if not args.build_only:
        # All compilation, linking and assembly capture precede every timing run.
        # There are no concurrent benchmark processes, including across CPUs.
        for cell in matrix:
            with (logs / (Path(cell["file"]).stem + ".txt")).open("w") as stream:
                run(["taskset", "-c", cell["cpu"], build / cell["layout"], args.rounds,
                     raw / cell["file"]], stdout=stream, stderr=subprocess.STDOUT)
        metadata["raw_sha256"] = {p.name: sha(p) for p in sorted(raw.glob("*.csv"))}
        command = record(["python3", "-B", source / "summarize.py", raw])
        save_metadata()
        with (output / "summary.txt").open("w") as stream:
            subprocess.run(command, cwd=repo, check=True, text=True, stdout=stream)
    print(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--highway", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path, help="new output directory; never overwritten")
    parser.add_argument("--cpus", required=True, help="comma-separated Linux affinity CPU IDs")
    parser.add_argument("--baseline-ref", default=BASELINE)
    parser.add_argument("--candidate-label", default="widetail",
                        help="descriptive candidate identity; frozen source hashes remain authoritative")
    parser.add_argument("--cxx", default="clang++-21")
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--rounds", type=int, default=16)
    parser.add_argument("--processes", type=int, default=3)
    parser.add_argument("--build-only", action="store_true")
    args = parser.parse_args()
    try:
        args.cpus = list(map(int, args.cpus.split(",")))
    except ValueError:
        parser.error("cpus must be comma-separated integers")
    if (not args.cpus or len(set(args.cpus)) != len(args.cpus) or
            not set(args.cpus).issubset(os.sched_getaffinity(0)) or args.rounds < 16 or
            args.rounds % 16 or args.processes < 1):
        parser.error("use available unique CPUs, positive processes, and a positive multiple of 16 rounds")
    if not re.fullmatch(r"[a-z][a-z0-9_-]{0,63}", args.candidate_label):
        parser.error("candidate-label must be 1..64 lowercase letters, digits, underscores or hyphens, starting with a letter")
    compare(args)


if __name__ == "__main__":
    main()
