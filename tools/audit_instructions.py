"""Audit object bytes, linked ISA boundaries and the isolated XGETBV exception."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
from isa_audit import arm, riscv, riscv_flow
from isa_audit.disassembly import closure, disassemble, edges, normalized, program
from isa_audit.sections import sections, verify_companion


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def verify_identity(table, mappings, symbol, expected):
    addresses = set()
    for line in table.splitlines():
        if "*UND*" in line or "*ABS*" in line:
            continue
        match = re.match(r"^([0-9a-fA-F]+)\s+.*?\bO\b\s+(\S+)\s+(?:[0-9a-fA-F]+\s+)?(\S+)$", line)
        if match and match[3].lstrip("_") == symbol:
            addresses.add(int(match[1], 16))
    if len(addresses) != 1:
        raise RuntimeError("linked artifact is missing its exported group identity")
    address = next(iter(addresses))
    images = [raw[address - base:address - base + 64] for base, _, _, raw in mappings.values()
              if base <= address and address + 64 <= base + len(raw)]
    if len(images) != 1 or images[0] != expected.encode():
        raise RuntimeError("exported group identity bytes do not match the compiled stamp")


def check(functions, addresses, manifest, component=None):
    try:
        if manifest["arch"] == "x86_64":
            from isa_audit import x86
            return x86.verify(functions, addresses, component["features"] if component else manifest["baseline_features"], allow_xgetbv=component is None)
        if manifest["arch"] == "aarch64":
            return arm.verify(functions, addresses, component["llvm_features"] if component else manifest["baseline_llvm_features"], manifest["os"])
        if manifest["arch"] == "riscv64":
            return riscv.verify(functions, addresses, component["llvm_features"] if component else manifest["baseline_llvm_features"], manifest.get("zig", "zig"))
        raise RuntimeError("instruction audit does not yet support " + manifest["arch"])
    except RuntimeError as error:
        profile = component["profile"] if component else "base"
        raise RuntimeError(f"{profile}: {error}") from error


def audit(manifest, artifact, groups, objects, symbol_companion=None, objdump=None):
    objdump = objdump or program("llvm-objdump", "/Library/Developer/CommandLineTools/usr/bin/llvm-objdump")
    companion_report = verify_companion(artifact, symbol_companion) if symbol_companion else None
    symbols_path = symbol_companion or artifact
    symbols = subprocess.run([objdump, "-t", str(symbols_path)], text=True, capture_output=True, check=True).stdout
    artifact_bytes = Path(artifact).read_bytes()
    _, mappings, _ = sections(artifact_bytes)
    identities = []
    components = []
    object_ids = {}
    baselines = {}
    for index, group in enumerate(manifest["groups"]):
        if index not in groups: raise RuntimeError("missing group identity inputs")
        stamp, baseline = groups[index]
        text = Path(stamp).read_text()
        identity = re.search(r'pub const build_id = "([0-9a-f]{64})";', text)
        if not identity: raise RuntimeError("missing compiled build identity")
        ids = dict(re.findall(r'\.profile = "([a-z0-9_]+)", \.sha256 = "([0-9a-f]{64})"', text))
        if sha(baseline) != ids.get("base"): raise RuntimeError("baseline identity object digest mismatch")
        verify_identity(symbols, mappings, group["identity_symbol"], identity[1])
        identities.append(identity[1]); baselines[index] = baseline
        object_ids.update({(index, profile): value for profile, value in ids.items()})
        for entry in group["components"]:
            component = dict(entry, group=index, key=(index, entry["profile"]))
            if component["key"] not in objects or sha(objects[component["key"]]) != ids.get(component["profile"]):
                raise RuntimeError("object digest mismatch for " + component["profile"])
            components.append(component)
    object_reports = []
    object_functions = {}
    low_report = None
    for index, baseline in baselines.items():
        functions = disassemble(baseline, objdump)
        object_reports.append({"group": index, "profile": "base", "sha256": object_ids[index, "base"], "instructions": check(functions, functions.keys(), manifest)})
    for component in components:
        functions = disassemble(objects[component["key"]], objdump)
        object_functions[component["key"]] = functions
        names = {name for f in functions.values() for name in f.names}
        if not set(component["symbols"]).issubset(names):
            raise RuntimeError("object is missing its declared ABI entry symbols")
        count = check(functions, functions.keys(), manifest, component)
        object_reports.append({"group": component["group"], "profile": component["profile"], "sha256": object_ids[component["key"]], "instructions": count})
        if manifest["arch"] == "x86_64" and low_report is None:
            from isa_audit import x86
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
    final = disassemble(symbols_path, objdump)
    roots = {part["key"]: {address for address, f in final.items() if f.names.intersection(part["symbols"])}
             for part in components}
    boundary = set().union(*roots.values())
    if manifest["arch"] == "riscv64":
        # Adjacent code can be reachable without belonging to the same object.
        # Keep it in ISA checks, but never inherit specialization from layout.
        attribution_graph, graph = riscv_flow.edges(final, boundary)
    else:
        attribution_graph = graph = edges(final, manifest["arch"])
    owners = {}
    for component in components:
        component_roots = roots[component["key"]]
        if not component_roots:
            raise RuntimeError("final artifact is missing declared kernel entries")
        attributed = set(component_roots)
        source_functions = object_functions[component["key"]]
        by_name = {}
        legal = {}
        def legal_helper(address):
            if address not in legal:
                try: check(final, [address], manifest, component)
                except RuntimeError: legal[address] = False
                else: legal[address] = True
            return legal[address]
        for source in source_functions.values():
            for name in source.names: by_name.setdefault(name, []).append(source)
        for address, function in final.items():
            candidates = [source for name in function.names for source in by_name.get(name, [])]
            if any(normalized(source, manifest["arch"]) == normalized(function, manifest["arch"]) for source in candidates):
                # A relocation can make identical helper bodies call different
                # targets. Only attribute orphan helpers when their entire call
                # closure is legal for this component. ABI-root closures remain
                # unconditional and fail the final audit on any ISA violation.
                if all(legal_helper(node) for node in closure(attribution_graph, {address})):
                    attributed.add(address)
        owners[component["key"]] = closure(attribution_graph, attributed)
    extra = set().union(*owners.values()) if owners else set()
    baseline_roots = set(final) - extra
    baseline_roots.update(address for address, f in final.items() if any(n.startswith("zev_panic_abi1_") or n.startswith("zev_observe_abi1_") for n in f.names))
    baseline_addresses = closure(graph, baseline_roots, boundary)
    linked_reports = [{"profile": "base", "functions": len(baseline_addresses), "instructions": check(final, baseline_addresses, manifest)}]
    for component in components:
        addresses = closure(graph, owners[component["key"]])
        linked_reports.append({"group": component["group"], "profile": component["profile"], "functions": len(addresses), "instructions": check(final, addresses, manifest, component)})
    covered = baseline_addresses | extra
    if covered != set(final):
        raise RuntimeError("unattributed linked functions remain")
    if manifest["arch"] == "x86_64":
        from isa_audit import x86
        guard = x86.verify_guard(final)
    else:
        guard = {"xgetbv": 0, "guarded_edges": 0}
    build_id = identities[0] if len(identities) == 1 else hashlib.sha256("".join(identities).encode()).hexdigest()
    return {"schema": "zev.audit/2", "status": "passed", "build_id": build_id, "build_ids": identities, "artifact_sha256": sha(artifact),
            "configuration": manifest, "objects": object_reports, "linked": linked_reports, "probe_guard": guard,
            "low_report": low_report, "symbol_companion": companion_report}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--manifest", required=True)
    parser.add_argument("--artifact", required=True)
    parser.add_argument("--symbols", help="Unstripped companion from the same link; runtime sections must match exactly")
    parser.add_argument("--group", nargs=3, action="append", required=True)
    parser.add_argument("--object", nargs=3, action="append", default=[])
    parser.add_argument("--output", required=True)
    parser.add_argument("--objdump")
    args = parser.parse_args()
    try:
        groups = {int(index): (stamp, baseline) for index, stamp, baseline in args.group}
        objects = {(int(index), profile): path for index, profile, path in args.object}
        result = audit(json.loads(Path(args.manifest).read_text()), args.artifact, groups, objects, args.symbols, args.objdump)
    except Exception as error:
        result = {"schema": "zev.audit/2", "status": "unverified", "error": str(error)}
        Path(args.output).write_text(json.dumps(result, indent=2) + "\n")
        print(result["error"], file=sys.stderr)
        return 1
    Path(args.output).write_text(json.dumps(result, indent=2) + "\n")
    print(f"ISA audit passed: {result['build_id']} artifact={result['artifact_sha256']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
