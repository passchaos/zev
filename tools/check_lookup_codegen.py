"""Check the lookup fixture's linked code against its target CPU."""
import argparse
import json
from pathlib import Path

from isa_audit import arm
from isa_audit.disassembly import disassemble
from release_report_checks import sha256


LOOKUPS = (
    # Symbol, output bytes, two tables, AArch64 TBL registers and count.
    ("zev_lookup16", 16, False, 1, 1),
    ("zev_lookup32", 32, False, 2, 2),
    ("zev_lookup64", 64, False, 4, 4),
    ("zev_lookup2x16", 16, True, 2, 1),
    ("zev_lookup2x32", 32, True, 4, 2),
    ("zev_lookup2x64", 64, True, 4, 8),
)

X86_BASELINE = {"cmov", "cx8", "fxsr", "mmx", "nopl", "sse", "sse2", "x87"}
X86_V3 = X86_BASELINE | {"avx", "avx2", "bmi", "bmi2", "cx16", "f16c", "fma", "lzcnt",
                         "movbe", "popcnt", "sahf", "sse3", "ssse3", "sse4_1", "sse4_2", "xsave"}
X86_VBMI = X86_V3 | {"avx512bw", "avx512f", "avx512vbmi"}
X86_FEATURES = {
    "baseline": X86_BASELINE,
    "x86_64_v3": X86_V3,
    "x86_64_v4": X86_V3 | {"avx512bw", "avx512cd", "avx512dq", "avx512f", "avx512vl"},
    "x86_64_v3+avx512vbmi": X86_VBMI,
    "x86_64_v3+avx512vbmi+avx512vl": X86_VBMI | {"avx512vl"},
}


def verify_arm(functions, by_name, os_name):
    records = {}
    for name, _, _, registers, count in LOOKUPS:
        address = by_name[name]
        instructions = functions[address].instructions
        tbl = [line for line in instructions if line.text.split()[0].split(".")[0] == "tbl"]
        if len(tbl) != count or any(((int.from_bytes(line.raw, "little") >> 13) & 3) + 1 != registers for line in tbl):
            raise RuntimeError(f"{name}: expected {count} TBL instructions with {registers} registers")
        if any(line.text.split()[0] in {"bl", "blr"} for line in instructions):
            raise RuntimeError(f"{name}: expected an inlined leaf")
        arm.verify(functions, [address], ["neon"], os_name)
        records[name] = {"table_registers": registers, "count": count,
                         "instructions": [line.text for line in instructions]}
    return records


def verify_x86(functions, by_name, cpu, os_name):
    from iced_x86 import FlowControl, Mnemonic, RegisterExt
    from isa_audit import x86

    features = X86_FEATURES[cpu]
    if cpu == "baseline" and os_name == "macos":
        # Zig chooses Core 2 for the macOS x86-64 baseline.
        features = features | {"cx16", "sse3", "ssse3"}
    x86.verify(functions, by_name.values(), features)

    shuffles = {Mnemonic.PSHUFB, Mnemonic.VPSHUFB}
    two_table_permutes = {Mnemonic.VPERMI2B, Mnemonic.VPERMT2B}
    permutes = two_table_permutes | {Mnemonic.VPERMB}
    records = {}
    for name, width, two_tables, _, _ in LOOKUPS:
        instructions = functions[by_name[name]].instructions
        decoded = [x86.decode(line) for line in instructions]
        if cpu != "baseline" or (width == 16 and "ssse3" in features):
            ips = {instruction.ip for instruction in decoded}
            for instruction in decoded:
                flow = instruction.flow_control
                if (flow in {FlowControl.CALL, FlowControl.INDIRECT_CALL, FlowControl.INDIRECT_BRANCH} or
                        (flow in {FlowControl.UNCONDITIONAL_BRANCH, FlowControl.CONDITIONAL_BRANCH} and
                         instruction.near_branch_target not in ips)):
                    raise RuntimeError(f"{name}: expected an inlined leaf, got {instruction}")

        shuffle_widths = [RegisterExt.size(i.op0_register) for i in decoded if i.mnemonic in shuffles]
        byte_permutes = [(i.mnemonic, RegisterExt.size(i.op0_register)) for i in decoded if i.mnemonic in permutes]
        expect_vbmi = "avx512vbmi" in features and (width == 64 or ("avx512vl" in features and (width == 32 or two_tables)))
        if expect_vbmi:
            allowed_permutes = two_table_permutes if two_tables else {Mnemonic.VPERMB}
            if not byte_permutes or any(mnemonic not in allowed_permutes or size != width for mnemonic, size in byte_permutes):
                operation = "VPERMI2B or VPERMT2B" if two_tables else "VPERMB"
                raise RuntimeError(f"{name}: expected a {width * 8}-bit {operation}")
        elif byte_permutes:
            raise RuntimeError(f"{name}: unexpected VBMI byte permute")
        elif "avx2" in features and width >= 32:
            allowed_widths = {32, 64} if cpu == "x86_64_v4" else {32}
            if not allowed_widths.intersection(shuffle_widths):
                expected = "YMM or ZMM" if cpu == "x86_64_v4" else "YMM"
                raise RuntimeError(f"{name}: expected {expected} VPSHUFB")
        elif width == 16 and "ssse3" in features and 16 not in shuffle_widths:
            raise RuntimeError(f"{name}: expected XMM PSHUFB or VPSHUFB")

        records[name] = {"pshufb_widths_bytes": shuffle_widths,
                         "vbmi_widths_bytes": [size for _, size in byte_permutes],
                         "instructions": [line.text for line in instructions]}
    return records


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--artifact", required=True, type=Path)
    parser.add_argument("--objdump", default="llvm-objdump")
    parser.add_argument("--os", choices=("macos", "linux"), required=True)
    parser.add_argument("--x86-cpu", choices=X86_FEATURES, help="check x86-64 code for the selected Zig CPU")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    functions = disassemble(args.artifact, args.objdump)
    addresses = {name: address for address, function in functions.items() for name in function.names}
    by_name = {}
    for name, *_ in LOOKUPS:
        if name not in addresses or not functions[addresses[name]].instructions:
            raise RuntimeError(f"missing final lookup instructions: {name}")
        by_name[name] = addresses[name]
    if args.x86_cpu:
        records = verify_x86(functions, by_name, args.x86_cpu, args.os)
        summary = f"x86_cpu={args.x86_cpu}"
    else:
        records = verify_arm(functions, by_name, args.os)
        summary = f"tbl_instructions={sum(record['count'] for record in records.values())}"
    if args.output:
        result = {"schema": "zev.lookup-codegen/1", "status": "passed",
                  "artifact_sha256": sha256(args.artifact), "os": args.os, "symbols": records}
        if args.x86_cpu:
            result["x86_cpu"] = args.x86_cpu
        args.output.write_text(json.dumps(result, indent=2) + "\n")
    print(f"lookup final symbols={len(records)} {summary} status=passed")


if __name__ == "__main__":
    main()
