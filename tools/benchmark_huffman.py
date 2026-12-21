"""Interleave real single-version Huffman and separately compiled experiments."""
import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile
import time
from comparison.archive import write, pack
from comparison.build import sha, text_size
from comparison.stats import summarize


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--build-dir", type=Path)
    parser.add_argument("--executable", type=Path)
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--audit-python")
    parser.add_argument("--rounds", type=int, default=32)
    parser.add_argument("--processes", type=int, default=3)
    parser.add_argument("--sample-ns", type=int, default=200_000)
    args = parser.parse_args()
    if min(args.rounds, args.processes, args.sample_ns) <= 0: parser.error("positive sampling parameters required")
    if (args.output / "summary.json").exists(): parser.error("preserve completed measurements with a new output path")
    repo = Path(__file__).resolve().parents[1]
    directory = args.build_dir.resolve() if args.build_dir else Path(tempfile.mkdtemp(prefix="zev-huffman-"))
    directory.mkdir(parents=True, exist_ok=True)
    commands = []
    if args.executable:
        executable = args.executable.resolve()
    else:
        steps = ["comparison-huffman-artifact", "test-huffman", "test-huffman-memory"]
        if args.audit_python: steps.append("test-huffman-audit")
        command = [args.zig, "build", *steps, "-Doptimize=ReleaseFast", "-j1", "--summary", "all", "--prefix", str(directory / "install"), "--cache-dir", str(directory / "zig-cache")]
        if args.audit_python: command.append("-Daudit-python=" + args.audit_python)
        started = time.monotonic()
        result = subprocess.run(command, cwd=repo, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=dict(os.environ, TRAE_ZIG_GUARD_DISABLED="1"))
        commands.append({"argv": command, "seconds": time.monotonic() - started, "exit_code": result.returncode, "output": result.stdout})
        (directory / "build.json").write_text(json.dumps(commands, indent=2) + "\n")
        if result.returncode: raise RuntimeError(result.stdout)
        executable = directory / "install/bin/zev-huffman-comparison"
    digest = sha(executable)
    snapshot = directory / ("zev-huffman-comparison-" + digest)
    if not snapshot.exists(): shutil.copy2(executable, snapshot)
    args.output.mkdir(parents=True, exist_ok=True)
    paths = set(subprocess.check_output(["git", "ls-files", "-co", "--exclude-standard"], cwd=repo, text=True).splitlines())
    environment = {"recorded_at": datetime.now(timezone.utc).isoformat(), "system": platform.system(), "release": platform.release(), "machine": platform.machine(),
                   "commands": commands, "artifact_sha256": digest, "artifact": str(snapshot), "text_bytes": text_size(executable),
                   "source_file_sha256": {name: sha(repo / name) for name in sorted(paths) if Path(name).suffix in {".zig", ".zon", ".py"}},
                   "corpus_sha256": sha(repo / "docs/evidence/huffman_corpus/manifest.json"), "vendor_sha256": sha(repo / "bench/reference/vort_huffman/provenance.json"),
                   "scope": "single-version Huffman group retained; exploratory CPU recompile, no frozen workload promotion",
                   "isa_audit": "test-huffman-audit passed" if args.audit_python and not args.executable else "not_asserted: separately supplied executable",
                   "cases": list(range(6)), "rounds": args.rounds, "independent_processes_per_case": args.processes}
    cache = (directory / "zig-cache/o") if not args.executable else (repo / ".zig-cache/o")
    reports = []
    for path in cache.glob("*/instruction_audit.json"):
        try: report = json.loads(path.read_text())
        except (OSError, ValueError): continue
        groups = report.get("configuration", {}).get("groups", [])
        if report.get("status") == "passed" and len(groups) == 2 and sorted(len(group["components"]) for group in groups) == [0, 1]:
            reports.append(path)
    if reports:
        report = max(reports, key=lambda path: path.stat().st_mtime)
        target = args.output / "isa-test-groups.json"
        shutil.copyfile(report, target)
        environment["isa_audit_report"] = {"file": target.name, "sha256": sha(target), "scope": "test single-version and experimental groups; host-native comparison object excluded"}
    (args.output / "environment.json").write_text(json.dumps(environment, indent=2) + "\n")
    results = []
    for case_index in environment["cases"]:
        for process in range(args.processes):
            print(f"Sampling Huffman case={case_index} process={process}", flush=True)
            command = [str(snapshot), str(case_index), str(args.rounds), str(args.sample_ns)]
            sampled = subprocess.run(command, text=True, capture_output=True)
            receipt = write(args.output / f"huffman-{case_index}-process-{process}.ndjson.gz", sampled.stdout)
            if sampled.returncode:
                (args.output / "failure.json").write_text(json.dumps({"command": command, "exit_code": sampled.returncode, "stderr": sampled.stderr}, indent=2) + "\n")
                raise RuntimeError(sampled.stderr)
            result = summarize([json.loads(line) for line in sampled.stdout.splitlines()])
            result.update(receipt, process=process)
            results.append(result)
            pair = result["paired"]["plan_baseline/plan_available"]
            print(f"  case={result['metadata']['case']} selected={result['metadata']['selected']} speedup={pair['median_speedup']:.3f} CI={pair['ci95']}", flush=True)
            (args.output / "summary.json").write_text(json.dumps({"schema": "zev.huffman-comparison/1", "complete": False, "results": results}, indent=2) + "\n")
    (args.output / "summary.json").write_text(json.dumps({"schema": "zev.huffman-comparison/1", "complete": True, "results": results}, indent=2) + "\n")
    pack(args.output)
    if os.environ.get("GITHUB_ACTIONS"):
        for result in results:
            if result["process"] != 0: continue
            info = result["metadata"]
            pair = result["paired"]["plan_baseline/plan_available"]
            print(f"::notice title=Huffman comparison::case={info['case']} single={info['single_mode']} Plan={info['single_plan_bytes']} selected={info['selected']} speedup={pair['median_speedup']:.6f} CI={pair['ci95']} artifact={digest}", flush=True)
    print(f"Archived {len(results)} Huffman comparisons to {args.output}", flush=True)


if __name__ == "__main__":
    main()
