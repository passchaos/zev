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
    parser.add_argument("--audit-python", help="Python with instruction decoder for isolated lexical consumers")
    parser.add_argument("--rounds", type=int, default=28)
    parser.add_argument("--workload", choices=["count", "lexical"], default="count")
    parser.add_argument("--processes", type=int, default=1)
    parser.add_argument("--cases", default="0:1:32,1:1:32,7:3:32,8:3:32,9:3:32,15:7:64,16:7:64,17:7:64,31:17:128,32:17:128,33:17:128,64:32:1024,127:32:1024,128:32:1024,129:32:1024,768:32:1024,1024:64:1024,8192:4096:4096",
                        help="lexical width:token_count:row_count cases")
    parser.add_argument("--prefer-from", type=int)
    parser.add_argument("--sample-ns", type=int, default=200_000)
    parser.add_argument("--lengths", default="0,1,7,15,16,17,31,32,33,63,64,65,127,128,129,511,512,513,4096,32768,262144,2097152,33554432,67108864")
    parser.add_argument("--offset", type=int, default=1)
    args = parser.parse_args()
    if args.audit_python and args.workload != "lexical": parser.error("comparison ISA audit currently supports lexical consumers")
    if args.rounds <= 0 or args.processes <= 0 or args.sample_ns <= 0 or not 0 <= args.offset <= (31 if args.workload == "lexical" else 63):
        parser.error("invalid rounds, processes, sample duration or offset")
    if args.workload == "lexical" and args.prefer_from is not None:
        parser.error("lexical shape policy has not been calibrated")
    if args.workload == "lexical":
        try:
            cases = [tuple(int(value) for value in case.split(":")) for case in args.cases.split(",")]
            if any(len(case) != 3 or not (0 <= case[0] <= 1 << 20 and 0 <= case[1] <= 1 << 20 and 1 <= case[2] <= 1 << 20 and case[0] * case[2] <= 1 << 28) for case in cases):
                raise ValueError("invalid shape")
        except ValueError:
            parser.error("cases must contain valid width:token_count:row_count shapes")
    else:
        try:
            cases = [(int(value),) for value in args.lengths.split(",")]
            if any(not 0 <= case[0] <= 1 << 30 for case in cases): raise ValueError("invalid length")
        except ValueError:
            parser.error("invalid count lengths")
    if len(set(cases)) != len(cases): parser.error("duplicate sampling cases")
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
                   "scope": ("countStarts, synthetic raw-byte inputs" if args.workload == "count" else "lexicalMeans, Hetu-compatible ordered f64/BF16 contract, synthetic weights and token IDs") + "; no default-policy promotion",
                   "independent_processes_per_case": args.processes}
    if platform.system() == "Darwin":
        environment["cache"] = {key: capture(["sysctl", "-n", key]) for key in ["hw.l1dcachesize", "hw.l2cachesize", "hw.l3cachesize", "hw.memsize", "machdep.cpu.brand_string"]}
    executable, metadata = build(repo, directory, args.highway.resolve(), args.fearless.resolve(), args.zig, args.clang, args.cargo, args.prefer_from, workload=args.workload, audit_python=args.audit_python)
    environment["build"] = metadata
    environment["text_size"] = capture(["size", str(executable)])
    (args.output / "environment.json").write_text(json.dumps(environment, indent=2) + "\n")
    results = []
    for case in cases:
        for process in range(args.processes):
            label = "-".join(str(value) for value in case)
            print(f"Sampling {args.workload} case={label}, process={process}, offset={args.offset}", flush=True)
            completed = subprocess.run([str(executable), *map(str, case), str(args.rounds), str(args.sample_ns), str(args.offset)], text=True, capture_output=True)
            suffix = f"-process-{process}" if args.processes > 1 else ""
            raw = args.output / f"{args.workload}-{label}-offset-{args.offset}{suffix}.ndjson.gz"
            receipt = archive(raw, completed.stdout)
            if completed.returncode:
                (args.output / "failure.json").write_text(json.dumps({"case": case, "process": process, "exit_code": completed.returncode, "stderr": completed.stderr}, indent=2) + "\n")
                raise RuntimeError(completed.stderr)
            result = summarize([json.loads(line) for line in completed.stdout.splitlines()])
            result.update(receipt, process=process)
            results.append(result)
            pair = result["paired"]["plan_baseline/plan_available"]
            print(f"  validated={result['metadata']['verified_inputs']} profile={result['metadata']['selected']} Plan speedup={pair['median_speedup']:.3f} CI={pair['ci95']}", flush=True)
            (args.output / "summary.json").write_text(json.dumps({"schema": "zev.comparison-summary/1", "complete": False, "results": results}, indent=2) + "\n")
    (args.output / "summary.json").write_text(json.dumps({"schema": "zev.comparison-summary/1", "complete": True, "results": results}, indent=2) + "\n")
    pack(args.output)
    print(f"Archived {len(results)} cases to {args.output}", flush=True)


if __name__ == "__main__":
    main()
