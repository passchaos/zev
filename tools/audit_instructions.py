"""Audit object bytes, linked ISA boundaries and the isolated XGETBV exception."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
from isa_audit import arm, x86
from isa_audit.disassembly import closure, disassemble, edges, normalized, program


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def check(functions, addresses, manifest, component=None):
    if manifest["arch"] == "x86_64":
        return x86.verify(functions, addresses, component["features"] if component else manifest["baseline_features"], allow_xgetbv=component is None)
    if manifest["arch"] == "aarch64":
        return arm.verify(functions, addresses, component["llvm_features"] if component else manifest["baseline_llvm_features"], manifest["os"])
    raise RuntimeError("instruction audit does not yet support " + manifest["arch"])


def audit(manifest, artifact, stamp, baseline, objects):
    text = Path(stamp).read_text()
    identity = re.search(r'pub const build_id = "([0-9a-f]{64})";', text)
    if not identity:
        raise RuntimeError("missing compiled build identity")
    object_ids = dict(re.findall(r'\.profile = "([a-z0-9_]+)", \.sha256 = "([0-9a-f]{64})"', text))
    if sha(baseline) != object_ids.get("base"):
        raise RuntimeError("baseline identity object digest mismatch")
    for component in manifest["components"]:
        profile = component["profile"]
        if profile not in objects or sha(objects[profile]) != object_ids.get(profile):
            raise RuntimeError("object digest mismatch for " + profile)
    objdump = program("llvm-objdump", "/Library/Developer/CommandLineTools/usr/bin/llvm-objdump")
    symbols = subprocess.run([objdump, "-t", str(artifact)], text=True, capture_output=True, check=True).stdout
    if manifest["identity_symbol"] not in symbols or identity[1].encode() not in Path(artifact).read_bytes():
        raise RuntimeError("linked artifact is missing its exported build identity")
    object_reports = []
    object_functions = {}
    low_report = None
    functions = disassemble(baseline, objdump)
    object_reports.append({"profile": "base", "sha256": object_ids["base"], "instructions": check(functions, functions.keys(), manifest)})
    for component in manifest["components"]:
        functions = disassemble(objects[component["profile"]], objdump)
        object_functions[component["profile"]] = functions
        names = {name for f in functions.values() for name in f.names}
        if not set(component["symbols"]).issubset(names):
            raise RuntimeError("object is missing its declared ABI entry symbols")
        count = check(functions, functions.keys(), manifest, component)
        object_reports.append({"profile": component["profile"], "sha256": object_ids[component["profile"]], "instructions": count})
        if manifest["arch"] == "x86_64" and low_report is None:
            baseline_features = set(manifest["baseline_features"])
            for f in functions.values():
                if low_report is not None: break
                for instruction in f.instructions:
                    extra = x86.requirements(instruction) - baseline_features
                    if not extra: continue
                    feature = sorted(extra)[0]
                    reduced = dict(component, features=[x for x in component["features"] if x != feature])
                    try: check(functions, functions.keys(), manifest, reduced)
                    except RuntimeError as error:
                        if feature not in str(error): raise
                        low_report = {"profile": component["profile"], "feature": feature, "rejected": True}
                    else: raise RuntimeError("actual-object low report was accepted")
                    break
    final = disassemble(artifact, objdump)
    graph = edges(final, manifest["arch"])
    owners = {}
    roots = {}
    for component in manifest["components"]:
        component_roots = {address for address, f in final.items() if f.names.intersection(component["symbols"])}
        if not component_roots:
            raise RuntimeError("final artifact is missing declared kernel entries")
        roots[component["profile"]] = component_roots
        attributed = set(component_roots)
        source_functions = object_functions[component["profile"]]
        by_name = {}
        for source in source_functions.values():
            for name in source.names: by_name.setdefault(name, []).append(source)
        for address, function in final.items():
            candidates = [source for name in function.names for source in by_name.get(name, [])]
            if any(normalized(source, manifest["arch"]) == normalized(function, manifest["arch"]) for source in candidates):
                attributed.add(address)
        owners[component["profile"]] = closure(graph, attributed)
    extra = set().union(*owners.values()) if owners else set()
    boundary = set().union(*roots.values()) if roots else set()
    baseline_roots = set(final) - extra
    baseline_roots.update(address for address, f in final.items() if any(n.startswith("zev_panic_abi1_") or n.startswith("zev_observe_abi1_") for n in f.names))
    baseline_addresses = closure(graph, baseline_roots, boundary)
    linked_reports = [{"profile": "base", "functions": len(baseline_addresses), "instructions": check(final, baseline_addresses, manifest)}]
    for component in manifest["components"]:
        addresses = owners[component["profile"]]
        linked_reports.append({"profile": component["profile"], "functions": len(addresses), "instructions": check(final, addresses, manifest, component)})
    covered = baseline_addresses | extra
    if covered != set(final):
        raise RuntimeError("unattributed linked functions remain")
    guard = x86.verify_guard(final) if manifest["arch"] == "x86_64" else {"xgetbv": 0, "guarded_edges": 0}
    return {"schema": "zev.audit/1", "status": "passed", "build_id": identity[1], "artifact_sha256": sha(artifact),
            "configuration": manifest, "objects": object_reports, "linked": linked_reports, "probe_guard": guard,
            "low_report": low_report}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--manifest", required=True)
    parser.add_argument("--artifact", required=True)
    parser.add_argument("--stamp", required=True)
    parser.add_argument("--baseline", required=True)
    parser.add_argument("--object", nargs=2, action="append", default=[])
    parser.add_argument("--output", required=True)
    args = parser.parse_args()
    try:
        result = audit(json.loads(Path(args.manifest).read_text()), args.artifact, args.stamp, args.baseline, dict(args.object))
    except Exception as error:
        result = {"schema": "zev.audit/1", "status": "unverified", "error": str(error)}
        Path(args.output).write_text(json.dumps(result, indent=2) + "\n")
        print(result["error"], file=sys.stderr)
        return 1
    Path(args.output).write_text(json.dumps(result, indent=2) + "\n")
    print(f"ISA audit passed: {result['build_id']} artifact={result['artifact_sha256']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
