"""Fit a lexical Plan over prepared Hetu requests, then replay disjoint holdouts."""
import argparse
import json
from pathlib import Path
import platform
import subprocess
import tempfile

from comparison.archive import pack, write
from comparison.build import build
from comparison.lexical_replay import CRITICAL, CRITICAL_RUNS, ROUNDS, RUNS, THRESHOLDS, choose, corpus, decide, sample_stats
from freeze_hetu_lexical import HETU, sha


def command(argv):
    return subprocess.check_output(argv, text=True).strip()


def verify_hetu(repo, hetu, zig, folder, paths):
    git = ["git", "-C", str(hetu)]
    if command([*git, "rev-parse", "HEAD"]) != HETU or subprocess.run([*git, "diff", "--quiet", "HEAD", "--"]).returncode:
        raise ValueError("Hetu must match the frozen tracked checkout")
    (folder / "src").symlink_to(hetu / "src", target_is_directory=True)
    wrapper = folder / "hetu.zig"
    wrapper.write_text('pub const lexical = @import("src/runtime/decision/clef/lexical.zig");\n'
                       'pub const preparation = @import("src/runtime/decision/clef/preparation.zig");\n'
                       'pub const safetensors = @import("src/formats/safetensors.zig");\n')
    exe = folder / "hetu-oracle"
    zig_args = [zig, "build-exe", "-OReleaseFast", "--dep", "hetu_lexical",
                f"-Mroot={repo / 'bench/comparison/hetu_lexical_oracle.zig'}", "-OReleaseFast", f"-Mhetu_lexical={wrapper}",
                f"-femit-bin={exe}", "--cache-dir", str(folder / "cache")]
    subprocess.run(zig_args, check=True)
    output = {}
    for split, path in paths.items():
        result = subprocess.run([exe, path], check=True, capture_output=True, text=True)
        output[split] = result.stderr.strip()
        print(output[split], flush=True)
    return {"commit": HETU, "command": zig_args, "artifact_sha256": sha(exe.read_bytes()), "checks": output}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("hetu", "highway", "fearless", "build-dir", "output"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--audit-python", required=True)
    args = parser.parse_args()
    if args.output.exists() and any(args.output.iterdir()):
        parser.error("choose an empty output directory")
    args.output.mkdir(parents=True, exist_ok=True)
    repo = Path(__file__).resolve().parents[1]
    environment = {"host": platform.platform(), "machine": platform.machine(), "zig": command([args.zig, "version"]),
                   "clang": command(["clang++", "--version"]), "rust": command(["rustc", "--version"]), "builds": []}
    if platform.system() == "Darwin":
        environment["cpu"] = command(["sysctl", "-n", "machdep.cpu.brand_string"])
    for name, location in [("highway", args.highway), ("fearless", args.fearless)]:
        if command(["git", "-C", str(location), "status", "--porcelain"]):
            parser.error("benchmark reference is not a clean checkout: " + name)
        environment[name] = command(["git", "-C", str(location), "rev-parse", "HEAD"])
    banks = corpus(repo / "docs/evidence/hetu_lexical_corpus")
    builds = {}
    with tempfile.TemporaryDirectory(prefix="zev-hetu-replay-") as tmp:
        folder = Path(tmp)
        paths = {split: folder / f"{split}.bin" for split in banks}
        for split, path in paths.items():
            path.write_bytes(banks[split][0])
        environment["hetu_oracle"] = verify_hetu(repo, args.hetu.resolve(), args.zig, folder, paths)
        for threshold in THRESHOLDS:
            exe, metadata = build(repo, args.build_dir.resolve(), args.highway.resolve(), args.fearless.resolve(), args.zig,
                                   "clang++", "cargo", threshold, workload="lexical", audit_python=args.audit_python, lexical_replay=True)
            builds[threshold] = exe
            environment["builds"].append({"threshold": threshold, **metadata})
            print(f"built lexical threshold {threshold}", flush=True)
        (args.output / "environment.json").write_text(json.dumps(environment, indent=2) + "\n")

        def sample(argv, label, threshold, bank=None, geometry=None):
            result = subprocess.run([builds[threshold], *map(str, argv)], text=True, capture_output=True, timeout=180)
            if result.returncode:
                raise RuntimeError(f"{label}: {result.stderr}")
            stats = sample_stats(result.stdout, threshold, bank, geometry)
            return {"threshold": threshold, "result": stats, **write(args.output / (label + ".ndjson.gz"), result.stdout)}

        def replay(split, label, threshold):
            return sample(["trace", paths[split], ROUNDS, 400_000], label, threshold, bank=banks[split])

        training = [replay("training", f"train-{cut}", cut) for cut in THRESHOLDS]
        chosen, reference = choose(training)
        print("lexical chosen", chosen, "reference", reference, flush=True)
        validation = [replay("validation", f"validation-{run}", chosen) for run in range(RUNS)]
        critical = []
        for shape in CRITICAL:
            label = "-".join(map(str, shape))
            for run in range(CRITICAL_RUNS):
                critical.append(dict(sample([*shape, ROUNDS, 400_000, 1], f"critical-{label}-{run}", chosen, geometry=shape), shape=shape))
            print("checked critical shape", label, flush=True)
        decision = decide(training, validation, critical)
        report = {"schema": "zev.hetu-lexical-calibration/1", "training": training, "validation": validation,
                  "critical": critical, "decision": decision, "default_library_policy_changed": False}
        (args.output / "summary.json").write_text(json.dumps(report, indent=2) + "\n")
        pack(args.output)
        print(decision, flush=True)


if __name__ == "__main__":
    main()
