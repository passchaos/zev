"""Prove release dispatcher entry loads, single calls and absence of hot loops."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

from hotpath.flow import verify
from isa_audit.disassembly import disassemble, program
from isa_audit.sections import sections


def layout(path, objdump):
    data = Path(path).read_bytes()
    table = subprocess.check_output([objdump, "-t", str(path)], text=True)
    symbols = []
    for line in table.splitlines():
        if "*UND*" in line:
            continue
        match = re.match(r"^([0-9a-fA-F]+)\s+.*\s_?zev_hot_layout$", line)
        if match:
            symbols.append(int(match[1], 16))
    if len(set(symbols)) != 1:
        raise RuntimeError("missing or ambiguous target-compiled Plan layout")
    address = symbols[0]
    _, mappings, _ = sections(data)
    images = [raw[address - base:address - base + 40] for base, _, _, raw in mappings.values() if base <= address and address + 40 <= base + len(raw)]
    if len(images) != 1:
        raise RuntimeError("Plan layout is outside one verified runtime section")
    values = [int.from_bytes(images[0][i:i + 8], "little") for i in range(0, 40, 8)]
    version, word, pointer, length, count = values
    if version != 1 or word != 8 or not 1 <= count <= 8 or any(n % word or n >= 65536 for n in (pointer, length)):
        raise RuntimeError("unsupported target Plan layout")
    return pointer, length, count


def audit(path, architecture, objdump=None):
    objdump = objdump or program("llvm-objdump", "/Library/Developer/CommandLineTools/usr/bin/llvm-objdump")
    pointer, length, count = layout(path, objdump)
    functions = disassemble(path, objdump)
    if any(name.startswith("zev_observe_abi1_") for function in functions.values() for name in function.names):
        raise RuntimeError("release fixture contains generated entry counters")
    reports = []
    for root, slots, expected in [("zev_hot_direct", frozenset(), 0), ("zev_hot_pointer", frozenset([pointer]), 1),
                                  ("zev_hot_length", frozenset(length + i * 8 for i in range(count)), 1)]:
        matches = [address for address, function in functions.items() if root in function.names]
        if len(matches) != 1:
            raise RuntimeError("missing or ambiguous hot-path root: " + root)
        reports.append(verify(functions, matches[0], architecture, slots, expected))
    return {"schema": "zev.hotpath/1", "status": "passed", "arch": architecture,
            "artifact_sha256": hashlib.sha256(Path(path).read_bytes()).hexdigest(),
            "layout": {"pointer_entry": pointer, "length_entry": length, "length_capacity": count},
            "generated_entry_counters": "absent",
            "roots": reports, "scope": "final fixture dispatcher CFG and Plan-entry provenance; behavior and ISA admission recorded separately"}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--arch", choices=["x86_64", "aarch64"], required=True)
    parser.add_argument("--artifact", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    report = audit(args.artifact, args.arch)
    args.output.write_text(json.dumps(report, indent=2) + "\n")
    print("Hot-path audit passed: direct=0 pointer=1 length=1 verified Plan entry calls")


if __name__ == "__main__":
    main()
