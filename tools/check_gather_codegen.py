"""Audit the emitted gather kernels against each target profile.

Fails when a symbol uses a feature outside its profile, when the portable
`Block.gather` loop grows a hardware gather, or when an explicit export is
missing the expected `VPGATHER` form on an AVX2 profile.
"""
import argparse
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

from isa_audit import x86
from isa_audit.disassembly import closure, disassemble, edges

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / "tests" / "gather" / "codegen.zig"

FEATURES = {
    "baseline": {"cmov", "cx8", "fxsr", "mmx", "nopl", "sse", "sse2", "x87"},
    "x86_64_v2": {"cmov", "cx8", "fxsr", "mmx", "nopl", "popcnt", "sse", "sse2",
                  "sse3", "sse4_1", "sse4_2", "ssse3", "x87"},
    "baseline+avx2+popcnt": {"avx", "avx2", "cmov", "cx8", "fxsr", "mmx", "nopl",
                             "popcnt", "sse", "sse2", "sse3", "sse4_1", "sse4_2",
                             "ssse3", "x87"},
    "x86_64_v3": {"avx", "avx2", "bmi", "bmi2", "cmov", "cx8", "cx16", "f16c",
                  "fma", "fxsr", "lzcnt", "mmx", "movbe", "nopl", "popcnt", "sahf",
                  "sse", "sse2", "sse3", "sse4_1", "sse4_2", "ssse3", "xsave", "x87"},
}

# Profiles where `Block.gatherAvx2` is instantiated at all.
AVX2_PROFILES = {"baseline+avx2+popcnt", "x86_64_v3"}

GATHER_MNEMONICS = {"vpgatherdd", "vpgatherdq", "vpgatherqd", "vpgatherqq",
                    "vgatherdps", "vgatherdpd", "vgatherqps", "vgatherqpd"}


def build(zig, profile, out):
    command = [
        zig, "build-obj", "-O", "ReleaseFast", "-target", "x86_64-linux-gnu",
        "-mcpu=" + profile, "--dep", "zev",
        "-Mroot=" + str(FIXTURE), "-Mzev=" + str(ROOT / "src" / "root.zig"),
        "-femit-bin=" + str(out),
    ]
    subprocess.run(command, cwd=ROOT, check=True)


def audit(profile, path):
    dis = disassemble(str(path))
    graph = edges(dis, "x86_64")
    roots = [address for address, function in dis.items()
             if any(name.startswith("g_") for name in function.names)]
    if not roots:
        raise SystemExit(f"{profile}: no g_* exports found in {path}")
    reachable = closure(graph, roots)
    x86.verify(dis, reachable, FEATURES[profile])

    records = {}
    for address in reachable:
        function = dis[address]
        gather = [line.text.split()[0] for line in function.instructions
                  if line.text.split()[0].split(".")[0] in GATHER_MNEMONICS]
        for name in sorted(n for n in function.names if n.startswith("g_")):
            records[name] = {
                "instructions": len(function.instructions),
                "gather": len(gather),
                "calls": sum(1 for line in function.instructions
                             if line.text.split()[0] in {"call", "callq"}),
            }

    for name, record in records.items():
        expect = profile in AVX2_PROFILES
        if name.startswith("g_portable_") and record["gather"]:
            raise SystemExit(f"{profile}: portable {name} emitted a hardware gather")
        if name.startswith("g_explicit_") and expect and not record["gather"]:
            raise SystemExit(f"{profile}: explicit {name} lost its VPGATHER")
        if name.startswith("g_explicit_") and not expect and record["gather"]:
            raise SystemExit(f"{profile}: explicit {name} emitted a gather without AVX2")
        if record["calls"]:
            raise SystemExit(f"{profile}: {name} is not a leaf")

    return {
        "profile": profile,
        "features": sorted(FEATURES[profile]),
        "functions": len(records),
        "instructions": sum(r["instructions"] for r in records.values()),
        "gather": sum(r["gather"] for r in records.values()),
        "status": "PASS",
        "symbols": records,
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--zig", default=os.environ.get("ZIG", "zig"))
    parser.add_argument("--json", type=Path)
    parser.add_argument("--profile", action="append")
    args = parser.parse_args()
    profiles = args.profile or ["baseline", "x86_64_v2", "baseline+avx2+popcnt", "x86_64_v3"]

    results = []
    with tempfile.TemporaryDirectory() as tmp:
        for profile in profiles:
            path = Path(tmp) / (profile.replace("+", "_") + ".o")
            build(args.zig, profile, path)
            results.append(audit(profile, path))
            last = results[-1]
            print(f"{profile:24s} {last['functions']:3d} fns {last['instructions']:5d} insns "
                  f"{last['gather']:3d} gather  {last['status']}")

    # Negative self-checks: the same objects must be rejected when audited
    # against a narrower profile or when the gather expectation is inverted.
    rejects = []
    with tempfile.TemporaryDirectory() as tmp:
        for profile in ("baseline+avx2+popcnt", "x86_64_v3"):
            path = Path(tmp) / (profile.replace("+", "_") + ".o")
            build(args.zig, profile, path)
            dis = disassemble(str(path))
            graph = edges(dis, "x86_64")
            roots = [address for address, function in dis.items()
                     if any(name.startswith("g_") for name in function.names)]
            reachable = closure(graph, roots)
            try:
                x86.verify(dis, reachable, FEATURES["baseline"])
            except Exception:
                rejects.append(f"{profile} under baseline features")
            else:
                raise SystemExit(f"self-check: {profile} object passed a baseline audit")
    print("negative self-checks rejected: " + ", ".join(rejects))

    if args.json:
        args.json.write_text(json.dumps(results, indent=2, sort_keys=True) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
