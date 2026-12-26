"""Audit the emitted compact/expand kernels against each profile.

Two fixtures are audited per profile:

* `tests/compact/network_codegen.zig` instantiates the target-neutral network
  backend alone (no public module), which lets the audit require every kernel to
  be a *leaf*: an out-of-line `memcpy`/`popcount` call would otherwise slip into
  the `baseline` profile, which has neither a byte shuffle nor `popcnt`.
* `tests/compact/dispatch_codegen.zig` instantiates the public `Block` dispatch,
  which also covers the grouped expansion backend and every earlier backend, and
  asserts the feature set plus a surviving vector register operand at every lane
  count.

Template: `tools/check_gather_codegen.py`.
"""
import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

from isa_audit import x86
from isa_audit.disassembly import closure, disassemble, edges

ROOT = Path(__file__).resolve().parents[1]
FIXTURES = {
    "network": (ROOT / "tests" / "compact" / "network_codegen.zig", "net",
                ROOT / "src" / "ops" / "compact_network_x86.zig"),
    "dispatch": (ROOT / "tests" / "compact" / "dispatch_codegen.zig", "zev",
                 ROOT / "src" / "root.zig"),
}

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

KERNEL = re.compile(r"^[nb]_(?:u|i|f)(?:8|16|32|64)x(\d+)_(?:compress|store|expand|load)$")

BMI_MNEMONICS = {"tzcnt", "blsi", "blsr", "blsmsk", "andn", "bextr", "shlx",
                 "shrx", "sarx", "pdep", "pext", "tzmsk", "blcs", "bzhi",
                 "mulx", "rorx"}


def build(zig, profile, fixture, module_name, module_root, out):
    command = [
        zig, "build-obj", "-O", "ReleaseFast", "-target", "x86_64-linux-gnu",
        "-mcpu=" + profile, "--dep", module_name,
        "-Mroot=" + str(fixture), "-M" + module_name + "=" + str(module_root),
        "-femit-bin=" + str(out),
    ]
    subprocess.run(command, cwd=ROOT, check=True)


def audit(profile, path, require_leaf):
    dis = disassemble(str(path))
    graph = edges(dis, "x86_64")
    roots = [address for address, function in dis.items()
             if any(KERNEL.match(name) for name in function.names)]
    if not roots:
        raise SystemExit(f"{profile}: no exported kernels found in {path}")
    reachable = closure(graph, roots)
    x86.verify(dis, reachable, FEATURES[profile])

    records = {}
    for address in reachable:
        function = dis[address]
        mnemonics = [line.text.split()[0] for line in function.instructions]
        vector = sum(1 for line in function.instructions
                     if "%xmm" in line.text or "%ymm" in line.text or "%zmm" in line.text)
        bmi = [m for m in mnemonics if m.split(".")[0] in BMI_MNEMONICS]
        for name in sorted(n for n in function.names if KERNEL.match(n)):
            records[name] = {
                "instructions": len(function.instructions),
                "lanes": int(KERNEL.match(name).group(1)),
                "vector": vector,
                "bmi": len(bmi),
                "calls": sum(1 for m in mnemonics if m in {"call", "callq"}),
            }

    for name, record in sorted(records.items()):
        if require_leaf and record["calls"]:
            raise SystemExit(f"{profile}: {name} is not a leaf (an out-of-line memcpy or popcount call)")
        # A single-lane shape has one element and therefore no permutable data.
        if record["lanes"] >= 2 and not record["vector"]:
            raise SystemExit(f"{profile}: {name} carries no vector register operand")
        if record["bmi"]:
            raise SystemExit(f"{profile}: {name} emitted BMI-only instructions")

    return {
        "profile": profile,
        "functions": len(records),
        "instructions": sum(r["instructions"] for r in records.values()),
        "min_vector": min(r["vector"] for r in records.values() if r["lanes"] >= 2),
        "max_instructions": max(r["instructions"] for r in records.values()),
        "with_calls": sum(1 for r in records.values() if r["calls"]),
        "status": "PASS",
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
            for kind, (fixture, module_name, module_root) in FIXTURES.items():
                path = Path(tmp) / f"{profile.replace('+', '_')}-{kind}.o"
                build(args.zig, profile, fixture, module_name, module_root, path)
                last = audit(profile, path, kind == "network")
                last["fixture"] = kind
                results.append(last)
                print(f"{profile:24s} {kind:8s} {last['functions']:3d} kernels "
                      f"{last['instructions']:6d} insns min-vector {last['min_vector']:3d} "
                      f"max-insns {last['max_instructions']:4d} calls {last['with_calls']:3d}  {last['status']}")

    # Negative self-check: the AVX2 and v3 objects must be rejected under the
    # baseline feature set, so the audit is not vacuous.
    rejects = []
    with tempfile.TemporaryDirectory() as tmp:
        for profile in ("baseline+avx2+popcnt", "x86_64_v3"):
            for kind, (fixture, module_name, module_root) in FIXTURES.items():
                path = Path(tmp) / f"{profile.replace('+', '_')}-{kind}.o"
                build(args.zig, profile, fixture, module_name, module_root, path)
                dis = disassemble(str(path))
                graph = edges(dis, "x86_64")
                roots = [address for address, function in dis.items()
                         if any(KERNEL.match(name) for name in function.names)]
                reachable = closure(graph, roots)
                try:
                    x86.verify(dis, reachable, FEATURES["baseline"])
                except Exception:
                    rejects.append(f"{profile}/{kind} under baseline features")
                else:
                    raise SystemExit(f"self-check: {profile}/{kind} object passed a baseline audit")
    print("negative self-checks rejected: " + ", ".join(rejects))

    if args.json:
        args.json.write_text(json.dumps(results, indent=2, sort_keys=True) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
