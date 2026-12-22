"""Check that the public lookup entry points lower to the intended NEON TBLs."""
import argparse
import json
from pathlib import Path

from isa_audit import arm
from isa_audit.disassembly import disassemble
from release_report_checks import sha256


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--artifact", required=True, type=Path)
    parser.add_argument("--objdump", default="llvm-objdump")
    parser.add_argument("--os", choices=("macos", "linux"), required=True)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    functions = disassemble(args.artifact, args.objdump)
    by_name = {name: address for address, function in functions.items() for name in function.names}
    records = {}
    for name, registers, count in (("zev_lookup32", 2, 2), ("zev_lookup64", 4, 4),
                                   ("zev_lookup2x16", 2, 1), ("zev_lookup2x32", 4, 2),
                                   ("zev_lookup2x64", 4, 8)):
        address = by_name[name]
        instructions = functions[address].instructions
        tbl = [line for line in instructions if line.text.split()[0].split(".")[0] == "tbl"]
        if len(tbl) != count or any(((int.from_bytes(line.raw, "little") >> 13) & 3) + 1 != registers for line in tbl):
            raise RuntimeError(f"{name}: expected {count} TBL instructions with {registers} registers")
        if any(line.text.split()[0] in {"bl", "blr"} for line in instructions):
            raise RuntimeError(f"{name}: expected an inlined leaf")
        arm.verify(functions, [address], ["neon"], args.os)
        records[name] = {"table_registers": registers, "count": count,
                         "instructions": [line.text for line in instructions]}
    if args.output:
        args.output.write_text(json.dumps({"schema": "zev.lookup-codegen/1", "status": "passed",
                                           "artifact_sha256": sha256(args.artifact), "os": args.os,
                                           "symbols": records}, indent=2) + "\n")
    print("lookup final symbols=5 tbl_instructions=17 status=passed")


if __name__ == "__main__":
    main()
