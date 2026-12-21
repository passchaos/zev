"""Build and sample the current SIMD core against real Highway and Fearless."""
import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import platform
import subprocess
import tempfile
from comparison.build import build, sha
from comparison.stats import summarize
from comparison.archive import write as archive, pack


def capture(argv):
    result = subprocess.run(argv, text=True, capture_output=True, env=dict(os.environ, TRAE_ZIG_GUARD_DISABLED="1"))
    return {"exit_code": result.returncode, "stdout": result.stdout.strip(), "stderr": result.stderr.strip()}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--highway", type=Path, required=True)
    parser.add_argument("--fearless", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--build-dir", type=Path)
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--clang", default="clang++")
    parser.add_argument("--cargo", default="cargo")
    parser.add_argument("--rounds", type=int, default=28)
    parser.add_argument("--prefer-from", type=int)
    parser.add_argument("--sample-ns", type=int, default=200_000)
    parser.add_argument("--lengths", default="0,1,7,15,16,17,31,32,33,63,64,65,127,128,129,511,512,513,4096,32768,262144,2097152,33554432,67108864")
    parser.add_argument("--offset", type=int, default=1)
    args = parser.parse_args()
    if (args.output / "summary.json").exists(): parser.error("use a new output directory to preserve previous measurements")
    repo = Path(__file__).resolve().parents[1]
    directory = args.build_dir.resolve() if args.build_dir else Path(tempfile.mkdtemp(prefix="zev-comparison-"))
    args.output.mkdir(parents=True, exist_ok=True)
    environment = {"recorded_at": datetime.now(timezone.utc).isoformat(), "system": platform.system(),
                   "release": platform.release(), "machine": platform.machine(),
                   "zig": capture([args.zig, "version"]), "clang": capture([args.clang, "--version"]),
                   "rust": capture(["rustc", "--version", "--verbose"]),
                   "highway_revision": capture(["git", "-C", str(args.highway), "rev-parse", "HEAD"]),
                   "fearless_revision": capture(["git", "-C", str(args.fearless), "rev-parse", "HEAD"]),
                   "scope": "countStarts, synthetic raw-byte inputs; no default-policy promotion"}
    if platform.system() == "Darwin":
        environment["cache"] = {key: capture(["sysctl", "-n", key]) for key in ["hw.l1dcachesize", "hw.l2cachesize", "hw.l3cachesize", "hw.memsize", "machdep.cpu.brand_string"]}
    executable, metadata = build(repo, directory, args.highway.resolve(), args.fearless.resolve(), args.zig, args.clang, args.cargo, args.prefer_from)
    environment["build"] = metadata
    environment["text_size"] = capture(["size", str(executable)])
    (args.output / "environment.json").write_text(json.dumps(environment, indent=2) + "\n")
    results = []
    for length in [int(value) for value in args.lengths.split(",")]:
        print(f"Sampling countStarts length={length}, offset={args.offset}", flush=True)
        completed = subprocess.run([str(executable), str(length), str(args.rounds), str(args.sample_ns), str(args.offset)], text=True, capture_output=True)
        raw = args.output / f"count-{length}-offset-{args.offset}.ndjson.gz"
        receipt = archive(raw, completed.stdout)
        if completed.returncode:
            (args.output / "failure.json").write_text(json.dumps({"length": length, "exit_code": completed.returncode, "stderr": completed.stderr}, indent=2) + "\n")
            raise RuntimeError(completed.stderr)
        result = summarize([json.loads(line) for line in completed.stdout.splitlines()])
        result.update(receipt)
        results.append(result)
        pair = result["paired"]["plan_baseline/plan_available"]
        print(f"  validated={result['metadata']['verified_inputs']} profile={result['metadata']['selected']} Plan speedup={pair['median_speedup']:.3f} CI={pair['ci95']}", flush=True)
        (args.output / "summary.json").write_text(json.dumps({"schema": "zev.comparison-summary/1", "complete": False, "results": results}, indent=2) + "\n")
    (args.output / "summary.json").write_text(json.dumps({"schema": "zev.comparison-summary/1", "complete": True, "results": results}, indent=2) + "\n")
    pack(args.output)
    print(f"Archived {len(results)} cases to {args.output}", flush=True)


if __name__ == "__main__":
    main()
