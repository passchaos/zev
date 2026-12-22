"""Fit real CRC Plan cases on frozen Vort data and replay independent holdouts."""
import argparse
import json
from pathlib import Path
import platform
import subprocess
import tempfile

from comparison.archive import pack, write
from comparison.build import build
from comparison.crc_trace import CRITICAL, CRITICAL_RUNS, POLYNOMIALS, ROUNDS, RUNS, THRESHOLDS, choose, corpus, decide, sample_stats
from freeze_vort_crc import VORT


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--vort", type=Path, required=True)
    parser.add_argument("--highway", type=Path, required=True)
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--audit-python", required=True)
    parser.add_argument("--build-dir", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    args.vort, args.highway = args.vort.resolve(), args.highway.resolve()
    for checkout in (args.vort, args.highway):
        if subprocess.check_output(["git", "-C", str(checkout), "status", "--porcelain"]):
            parser.error("expected a clean checkout: " + str(checkout))
    if subprocess.check_output(["git", "-C", str(args.vort), "rev-parse", "HEAD"], text=True).strip() != VORT:
        parser.error("use the Vort commit recorded with the frozen input")
    if args.output.exists() and any(args.output.iterdir()):
        parser.error("choose an empty output directory")
    args.output.mkdir(parents=True, exist_ok=True)
    repo = Path(__file__).resolve().parents[1]
    banks = corpus(repo / "docs/evidence/vort_crc_corpus")

    def command(argv):
        return subprocess.check_output(argv, text=True).strip()

    environment = {"host": platform.platform(), "machine": platform.machine(), "zig": command([args.zig, "version"]),
                   "clang": command(["clang++", "--version"]), "vort": VORT,
                   "highway": command(["git", "-C", str(args.highway), "rev-parse", "HEAD"]), "builds": []}
    if platform.system() == "Darwin":
        environment["cpu"] = command(["sysctl", "-n", "machdep.cpu.brand_string"])
    builds = {}
    for cut in THRESHOLDS:
        exe, metadata = build(repo, args.build_dir.resolve(), args.highway, None, args.zig, "clang++", "cargo", cut,
                              workload="crc", audit_python=args.audit_python, vort=args.vort)
        builds[cut] = exe
        environment["builds"].append({"threshold": cut, **metadata})
        print(f"built CRC threshold {cut}", flush=True)
    (args.output / "environment.json").write_text(json.dumps(environment, indent=2) + "\n")

    def sample(argv, label, polynomial, threshold, manifest=None, length=None):
        process = subprocess.run([str(builds[threshold]), *map(str, argv)], capture_output=True, text=True, timeout=180)
        if process.returncode:
            raise RuntimeError(f"{label}: {process.stderr}")
        result = sample_stats(process.stdout, polynomial, threshold, manifest, length)
        return {"threshold": threshold, "result": result, **write(args.output / (label + ".ndjson.gz"), process.stdout)}

    results = {}
    with tempfile.TemporaryDirectory(prefix="zev-crc-banks-") as tmp:
        for key, (data, _) in banks.items():
            (Path(tmp) / ("-".join(key) + ".bin")).write_bytes(data)
        for kind, polynomial in enumerate(POLYNOMIALS):
            def replay(split, label, threshold):
                return sample(["trace", Path(tmp) / f"{split}-{polynomial}.bin", ROUNDS, 400_000], label, polynomial, threshold, banks[split, polynomial][1])

            training = [replay("training", f"{polynomial}-train-{cut}", cut) for cut in THRESHOLDS]
            chosen, reference = choose(training)
            print(polynomial, "chosen", chosen, "reference", reference, flush=True)
            validation = [replay("validation", f"{polynomial}-validation-{run}", chosen) for run in range(RUNS)]
            critical = [dict(sample([length, kind, ROUNDS, 400_000, 1, 0xdeadbeef, int(length == 128 and run == 0)], f"{polynomial}-critical-{length}-{run}",
                                    polynomial, chosen, length=length), length=length)
                        for length in CRITICAL for run in range(CRITICAL_RUNS)]
            decision = decide(training, validation, critical)
            results[polynomial] = {"training": training, "validation": validation, "critical": critical, "decision": decision}
            print(polynomial, decision, flush=True)
    report = {"schema": "zev.vort-crc-calibration/1", "results": results, "default_library_policy_changed": False}
    (args.output / "summary.json").write_text(json.dumps(report, indent=2) + "\n")
    pack(args.output)


if __name__ == "__main__":
    main()
