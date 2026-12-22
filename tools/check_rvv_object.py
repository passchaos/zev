"""Audit the raw RVV object; this is not a final linked/runtime Plan certificate."""
import argparse
import hashlib
import json
from pathlib import Path
from isa_audit.disassembly import disassemble
from isa_audit import riscv


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--object", type=Path, required=True)
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--objdump", default="llvm-objdump")
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    manifest = json.loads(args.manifest.read_text())
    functions = disassemble(args.object, args.objdump)
    names = {name for function in functions.values() for name in function.names}
    if not set(manifest["symbols"]).issubset(names):
        raise RuntimeError("missing RVV scalar ABI entry")
    count = riscv.verify(functions, functions, manifest["llvm_features"], args.zig)
    inventory = {}
    for function in functions.values():
        for instruction in function.instructions:
            mnemonic = instruction.text.split()[0]
            inventory[mnemonic] = inventory.get(mnemonic, 0) + 1
    for name in ["vsetvli", "vle8.v", "vand.vx", "vmsne.vx", "vcpop.m"]:
        if not inventory.get(name):
            raise RuntimeError("missing actual RVV instruction: " + name)
    try:
        riscv.verify(functions, functions, manifest["baseline_llvm_features"], args.zig)
    except RuntimeError as error:
        rejection = str(error)
        if "vector" not in rejection and "requires the following" not in rejection:
            raise
    else:
        raise RuntimeError("actual RVV object accepted with baseline permissions")
    result = {"schema": "zev.rvv-object/1", "status": "passed", "configuration": manifest,
              "object_sha256": hashlib.sha256(args.object.read_bytes()).hexdigest(),
              "instructions": count, "inventory": inventory, "low_report_rejected": True,
              "low_report_error": rejection,
              "scope": "raw object and scalar ABI only; target execution, final ISA isolation and thread-bound Plan remain unverified"}
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    print("RVV object instructions=" + str(count) + " low_report=rejected")


if __name__ == "__main__":
    main()
