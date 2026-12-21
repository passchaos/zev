"""Sample streaming CRC-32 and CRC-32C against real Highway implementations."""
import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import platform
import subprocess
import tempfile
from benchmark_workloads import capture
from comparison.archive import write, pack
from comparison.build import build
from comparison.stats import summarize


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--highway", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--build-dir", type=Path)
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--clang", default="clang++")
    parser.add_argument("--audit-python")
    parser.add_argument("--rounds", type=int, default=22)
    parser.add_argument("--processes", type=int, default=3)
    parser.add_argument("--sample-ns", type=int, default=200_000)
    parser.add_argument("--lengths", default="0,1,7,15,16,17,127,128,129,4096,65536,1048576,16777216")
    parser.add_argument("--offset", type=int, default=1)
    parser.add_argument("--previous", type=lambda value: int(value, 0), default=0xdeadbeef)
    args = parser.parse_args()
    if args.rounds <= 0 or args.processes <= 0 or args.sample_ns <= 0 or not 0 <= args.offset <= 63 or not 0 <= args.previous <= 0xffffffff:
        parser.error("invalid sampling arguments")
    try:
        lengths = [int(value) for value in args.lengths.split(",")]
        if len(set(lengths)) != len(lengths) or any(not 0 <= value <= 1 << 28 for value in lengths): raise ValueError()
    except ValueError:
        parser.error("invalid or duplicate lengths")
    if (args.output / "summary.json").exists(): parser.error("use a new output directory to preserve previous measurements")
    repo = Path(__file__).resolve().parents[1]
    directory = args.build_dir.resolve() if args.build_dir else Path(tempfile.mkdtemp(prefix="zev-crc-"))
    args.output.mkdir(parents=True, exist_ok=True)
    environment = {"recorded_at": datetime.now(timezone.utc).isoformat(), "system": platform.system(), "release": platform.release(), "machine": platform.machine(),
                   "zig": capture([args.zig, "version"]), "clang": capture([args.clang, "--version"]),
                   "highway_revision": capture(["git", "-C", str(args.highway), "rev-parse", "HEAD"]),
                   "scope": "streaming IEEE CRC-32 and CRC-32C, synthetic bytes; no default-policy promotion",
                   "fearless": "not_run: no CRC adapter in this comparison", "independent_processes_per_case": args.processes,
                   "lengths": lengths, "polynomials": ["ieee", "castagnoli"], "rounds": args.rounds, "offset": args.offset, "previous": args.previous}
    if platform.system() == "Darwin":
        environment["cache"] = {key: capture(["sysctl", "-n", key]) for key in ["hw.l1dcachesize", "hw.l2cachesize", "hw.l3cachesize", "machdep.cpu.brand_string"]}
    executable, metadata = build(repo, directory, args.highway.resolve(), None, args.zig, args.clang, "cargo", workload="crc", audit_python=args.audit_python)
    environment["build"] = metadata
    (args.output / "environment.json").write_text(json.dumps(environment, indent=2) + "\n")
    results = []
    for length in lengths:
        for kind, polynomial in enumerate(["ieee", "castagnoli"]):
            for process in range(args.processes):
                print(f"Sampling {polynomial} length={length} process={process}", flush=True)
                command = [str(executable), str(length), str(kind), str(args.rounds), str(args.sample_ns), str(args.offset), str(args.previous)]
                sampled = subprocess.run(command, text=True, capture_output=True)
                receipt = write(args.output / f"{polynomial}-{length}-offset-{args.offset}-process-{process}.ndjson.gz", sampled.stdout)
                if sampled.returncode:
                    (args.output / "failure.json").write_text(json.dumps({"command": command, "exit_code": sampled.returncode, "stderr": sampled.stderr}, indent=2) + "\n")
                    raise RuntimeError(sampled.stderr)
                result = summarize([json.loads(line) for line in sampled.stdout.splitlines()])
                result.update(receipt, process=process)
                results.append(result)
                pair = result["paired"]["plan_baseline/plan_available"]
                print(f"  checked={result['metadata']['verified_inputs']} selected={result['metadata']['selected']} speedup={pair['median_speedup']:.3f} CI={pair['ci95']}", flush=True)
                (args.output / "summary.json").write_text(json.dumps({"schema": "zev.comparison-summary/1", "complete": False, "results": results}, indent=2) + "\n")
    (args.output / "summary.json").write_text(json.dumps({"schema": "zev.comparison-summary/1", "complete": True, "results": results}, indent=2) + "\n")
    pack(args.output)
    print(f"Archived {len(results)} CRC comparisons to {args.output}", flush=True)


if __name__ == "__main__":
    main()
