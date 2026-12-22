"""Check the final ISA audit against controlled, never-executed RISC-V ELF fixtures."""

import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

from audit_instructions import audit, sha


BASE = """
.text
.option norvc
.globl base_helper
.type base_helper,@function
base_helper:
    nop
    ret
.size base_helper, .-base_helper
.section .rodata
.globl flow_id
.type flow_id,@object
flow_id:
    .ascii "{identity}"
.size flow_id, .-flow_id
"""

VECTOR_ASM = """
.text
.attribute arch, "rv64imafdcv"
.option arch, +v
.option norvc
"""

VECTOR_ENTRY = """
.globl flow_entry
.type flow_entry,@function
flow_entry:
{body}
.size flow_entry, .-flow_entry
"""

VECTOR_HELPER = """
.globl vector_helper
.type vector_helper,@function
vector_helper:
    nop
    vsetvli zero, a0, e8, m1, ta, ma
    ret
.size vector_helper, .-vector_helper
"""

CONSUMER = """
.text
.option norvc
.option norelax
.globl _start
.type _start,@function
_start:
{body}
.size _start, .-_start
"""


def check_fixtures(directory, zig, objdump):
    command = [zig, "cc", "-target", "riscv64-linux-musl"]

    def assemble(name, source):
        path = directory / (name + ".S")
        path.write_text(source)
        obj = path.with_suffix(".o")
        subprocess.run([*command, "-c", str(path), "-o", str(obj)], check=True)
        return obj

    entry = VECTOR_ENTRY.format(body="    nop\n    j vector_helper")
    identity = hashlib.sha256((BASE + VECTOR_ASM + entry + VECTOR_HELPER).encode()).hexdigest()
    base = assemble("baseline", BASE.format(identity=identity))
    vector = assemble("vector", VECTOR_ASM + entry + VECTOR_HELPER)
    adjacent_entry = assemble("adjacent_entry", VECTOR_ASM + VECTOR_ENTRY.format(body="    nop"))
    adjacent_helper = assemble("adjacent_helper", VECTOR_ASM + VECTOR_HELPER)
    stamp = directory / "build_stamp.zig"
    features = ["m", "a", "f", "d", "c", "zicsr", "zifencei"]
    manifest = {"arch": "riscv64", "os": "linux", "zig": zig,
                "baseline_llvm_features": features,
                "groups": [{"identity_symbol": "flow_id", "components": [
                    {"profile": "riscv_v", "llvm_features": features + ["v"], "symbols": ["flow_entry"]}]}]}
    materialize = """
.Lpc:
    auipc t0, %pcrel_hi(vector_helper+4)
    addi t1, t0, %pcrel_lo(.Lpc)
    jr t1
"""
    results = []
    for name, body, expected in (
        ("baseline_interior", "j base_helper+4", None),
        ("rvv_helper_interior", "j vector_helper+4", "base: encoded RVV instruction"),
        ("rvv_materialized_helper_interior", materialize, "base: encoded RVV instruction"),
        ("rvv_abi_interior", "j flow_entry+4", "interior of an ABI entry"),
        ("instruction_halfword", "j base_helper+2", "without a decoded instruction"),
        ("rvv_abi_fallthrough", "nop", "enters an ABI entry"),
        ("unowned_rvv_fallthrough", "j base_helper+4", "base: encoded RVV instruction"),
    ):
        consumer = assemble(name, CONSUMER.format(body=body))
        elf = directory / name
        vector_objects = [adjacent_entry, adjacent_helper] if name == "unowned_rvv_fallthrough" else [vector]
        linked_vector = vector_objects[0]
        stamp.write_text(f'pub const build_id = "{identity}";\n'
                         f'.profile = "base", .sha256 = "{sha(base)}"\n'
                         f'.profile = "riscv_v", .sha256 = "{sha(linked_vector)}"\n')
        subprocess.run([*command, "-nostdlib", "-static",
                        str(consumer), *map(str, vector_objects), str(base), "-o", str(elf)], check=True)
        row = {"case": name, "artifact_sha256": sha(elf)}
        try:
            audit(manifest, elf, {0: (stamp, base)}, {(0, "riscv_v"): linked_vector}, objdump=objdump)
        except RuntimeError as exc:
            if expected is None or expected not in str(exc):
                raise
            row.update(result="rejected", diagnostic=str(exc))
        else:
            if expected is not None:
                raise RuntimeError(f"ISA audit accepted {name} sha256={row['artifact_sha256']}")
            row["result"] = "passed"
        results.append(row)
        print(name, row["result"], row.get("diagnostic", ""), flush=True)
    return {"schema": "zev.riscv-linked-flow/1", "status": "passed", "cases": results}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--objdump", default="llvm-objdump")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="zev-riscv-flow-") as temp:
        report = check_fixtures(Path(temp), args.zig, args.objdump)
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
