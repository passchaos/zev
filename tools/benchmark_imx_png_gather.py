"""Compare short row kernels within a single imx decoder executable."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path
import statistics
import subprocess

from comparison.stats import paired


MODES = ("word_a", "word_b", "gather", "fixed8", "scalar8")
XMM_MODES = ("xmm_base", "xmm4")
SHAPES = (
    ("gray16-w07", "expand"), ("gray35-w17", "prepare"),
    ("gray16-w08", "expand"), ("gray16-w08", "decode"),
    ("kodim17-w08-p64", "expand"), ("kodim17-w08-p64", "decode"),
    ("kodim23-w16-p256", "decode"), ("kodim17-w31-p64", "decode"),
)
HEAP = ("allocations", "requested_bytes", "peak_live_bytes")
ENV = {"PATH": "/usr/bin:/bin", "LANG": "C", "LC_ALL": "C", "TZ": "UTC"}


def sha(data):
    return hashlib.sha256(data).hexdigest()


def run(worker, case, stage, mode, iterations, args, audit=False):
    actual_mode = "word" if mode in MODES[:2] else mode
    command = ["taskset", "-c", str(args.cpu), str(worker.resolve()),
               str(args.fixtures.resolve() / case["name"]), stage, str(iterations), actual_mode]
    child = json.loads(subprocess.check_output(command, timeout=30, env=ENV))
    prepared = stage == "prepare"
    expected = {
        "cpu": args.cpu, "stage": stage, "mode": actual_mode, "iterations": iterations,
        "width": case["width"], "height": case["height"], "entries": case["entries"],
        "source_sha256": case["png_sha256"], "indices_sha256": case["indices_sha256"],
        "output_sha256": case["prepared_sha256" if prepared else "pixel_sha256"],
        "output_bytes": 1024 if prepared else case["width"] * case["height"] * len(case["channels"]),
    }
    if audit:
        uses_gather = actual_mode != "word" and not (actual_mode == "scalar8" and case["width"] == 8)
        expected["gather_blocks_audit"] = case["gather_blocks"] if uses_gather and not prepared else 0
    if any(child[key] != value for key, value in expected.items()):
        raise ValueError(f"output or route mismatch for {case['name']} {stage} {mode}")
    if len(child["samples_ns"]) != 3 or min(child["samples_ns"]) <= 0:
        raise ValueError("invalid phase timings")
    return child


def validate_heap(children):
    if len({tuple(child[k] for k in HEAP) for child in children}) != 1:
        raise ValueError("heap metrics differ across kernel choices")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("worker", "audit", "fixtures", "plan", "output"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    parser.add_argument("--cpu", type=int, default=8)
    parser.add_argument("--rounds", type=int)
    parser.add_argument("--xmm", action="store_true", help="compare both four-lane gather paths on width-eight inputs")
    args = parser.parse_args()
    modes = (*MODES, *XMM_MODES) if args.xmm else MODES
    shapes = SHAPES[:6] if args.xmm else SHAPES
    if args.rounds is None:
        args.rounds = 4 * len(modes)
    if args.rounds < 2 * len(modes) or args.rounds % (2 * len(modes)):
        parser.error("rounds must be a positive multiple of twice the number of benchmark modes")
    manifest = json.loads((args.fixtures / "manifest.json").read_bytes())
    cases = {case["name"]: case for case in manifest["cases"]}
    plan = {(row["case"], row["stage"]): row["iterations"] for row in json.loads(args.plan.read_bytes())}
    args.output.mkdir(parents=True)
    audit_rows = []
    for case in cases.values():
        for stage in case["audit_stages"]:
            children = {mode: run(args.audit, case, stage, mode, 1, args, audit=True)
                        for mode in ("word_a", *modes[2:])}
            validate_heap(children.values())
            audit_rows.append({"case": case["name"], "stage": stage, "modes": children})
    (args.output / "audit.json").write_text(json.dumps(audit_rows, indent=2) + "\n")
    print(f"validated {len(audit_rows)} decoder and expansion cases with {len(modes) - 1} modes", flush=True)

    results = []
    raw_path = args.output / "samples.ndjson.gz"
    with raw_path.open("wb") as raw, gzip.GzipFile(fileobj=raw, mode="wb", mtime=0) as archive:
        for name, stage in shapes:
            iterations = plan[name, stage]
            values = {mode: [] for mode in modes}
            for round_number in range(args.rounds):
                order = [modes[(round_number // 2 + (i if round_number % 2 == 0 else len(modes) - 1 - i)) % len(modes)]
                         for i in range(len(modes))]
                children = {mode: run(args.worker, cases[name], stage, mode, iterations, args) for mode in order}
                validate_heap(children.values())
                archive.write((json.dumps({"case": name, "stage": stage, "round": round_number,
                                           "order": order, "modes": children}) + "\n").encode())
                for mode, child in children.items():
                    values[mode].append(statistics.median(child["samples_ns"]) / iterations)
            item = {"case": name, "stage": stage, "iterations": iterations,
                    "median_ns": {mode: statistics.median(times) for mode, times in values.items()},
                    "paired": {mode: paired(values["word_a"], values[mode]) for mode in modes[1:]}}
            if args.xmm:
                item["xmm4_over_base"] = paired(values["xmm_base"], values["xmm4"])
            results.append(item)
            print(name, stage, {m: round(v["median_speedup"], 4) for m, v in item["paired"].items()}, flush=True)
    report = {"schema": "zev.imx-png-gather-same-elf/1", "cpu": args.cpu, "rounds": args.rounds,
              "modes": modes,
              "bin_sha256": sha(args.worker.read_bytes()), "audit_bin_sha256": sha(args.audit.read_bytes()),
              "audit_rows": len(audit_rows), "raw_sha256": sha(raw_path.read_bytes()), "cases": results}
    (args.output / "summary.json").write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
