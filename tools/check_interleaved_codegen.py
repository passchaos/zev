"""Check structure instructions in the final linked AArch64 layout fixture."""
import argparse
import hashlib
import json
from pathlib import Path

from isa_audit import arm
from isa_audit.disassembly import disassemble


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--artifact", type=Path, required=True)
    parser.add_argument("--objdump", default="llvm-objdump")
    parser.add_argument("--os", choices=["linux", "macos"], required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    functions = disassemble(args.artifact, args.objdump)
    by_name = {name: (address, f) for address, f in functions.items() for name in f.names}
    reports = {}
    for bits in [8, 16, 32, 64]:
        for width in [8, 16]:
            if width == 8 and bits == 64:
                continue
            arrangement = str(width * 8 // bits) + {8: "b", 16: "h", 32: "s", 64: "d"}[bits]
            for channels in [2, 3, 4]:
                name = f"zev_layout_u{bits}_{width}_{channels}"
                if name not in by_name:
                    raise RuntimeError("missing final kernel: " + name)
                address, function = by_name[name]
                texts = [i.text for i in function.instructions]
                # ObjDump uses either ld2.16b {v0,...} or ld2 {v0.16b,...}.
                for operation in ["ld", "st"]:
                    selected = [s for s in texts if s.split()[0].split(".")[0] == operation + str(channels)]
                    if len(selected) != 1 or arrangement not in selected[0]:
                        raise RuntimeError(f"{name} requires one exact {operation}{channels}.{arrangement}")
                count = arm.verify(functions, [address], ["neon"], args.os)
                reports[name] = {"instructions": count, "arrangement": arrangement, "load": 1, "store": 1}
    result = {"schema": "zev.interleaved-codegen/1", "status": "passed", "os": args.os,
              "artifact_sha256": hashlib.sha256(args.artifact.read_bytes()).hexdigest(), "kernels": reports,
              "scope": "21 exported final layout kernels use only baseline AArch64 plus NEON; no runtime Plan or throughput claim"}
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    print("interleaved final kernels=21 exact_structure_instructions=42 status=passed")


if __name__ == "__main__":
    main()
