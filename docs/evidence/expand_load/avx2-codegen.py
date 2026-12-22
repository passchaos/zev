"""Audit the linked x86-64-v3 ELFs from the two expand campaigns."""

import argparse
import gzip
import hashlib
import json
from pathlib import Path
import re
import subprocess


SYMBOL = re.compile(
    r"^([0-9a-f]+)\s+\w\s+F\s+\.text\s+([0-9a-f]+)\s+"
    r"(kernels\.Expand\(root,(?:(i8|u8),)?(8|16|32),(true|false)\)\.run(?:\.\d+)?)$",
    re.MULTILINE,
)
INSTRUCTION = re.compile(r"^\s*([0-9a-f]+):\s+((?:[0-9a-f]{2}\s+)+)(\S.*)$")
SOURCE = re.compile(r"^; .*?/sources/((?:zev-(previous|current)/src|driver)/.*)$")
VECTOR = re.compile(r"%([xy])mm\d+")
TARGET = "x86_64-linux-gnu"
CPU = "x86_64_v3"
PREDICATE_SCHEMA = "zev.expand-predicate-avx2/1"


def sha(data):
    return hashlib.sha256(data).hexdigest()


def objdump(program, *args):
    return subprocess.check_output([program, *args], text=True)


def read_build(directory):
    artifact = directory / "expand-compare"
    elf = artifact.read_bytes()
    manifest = (directory / "build.json").read_bytes()
    build = json.loads(manifest)
    if elf[:6] != b"\x7fELF\x02\x01" or elf[16:18] not in (b"\x02\x00", b"\x03\x00") or elf[18:20] != b"\x3e\x00":
        raise ValueError(f"{artifact} must be a linked x86-64 ELF")
    if sha(elf) != build["executable_sha256"]:
        raise ValueError(f"{artifact} SHA-256 differs from build.json")
    cxx, zig = build["commands"]
    optimizes = [arg for arg in zig if arg.startswith("-O")]
    cpus = [arg for arg in zig if arg.startswith("-mcpu=")]
    targets = [value for option, value in zip(zig, zig[1:]) if option == "-target"]
    modules = [arg for arg in zig if arg.startswith("-M")]
    expected_modules = (
        ("-Mroot=", "/sources/driver/worker.zig"),
        ("-Mzev=", "/sources/zev-current/src/root.zig"),
        ("-Mzev_previous=", "/sources/zev-previous/src/root.zig"),
    )
    if (zig[1] != "build-exe" or "-fllvm" not in zig or build["zig"] != "0.16.0" or
            "-march=x86-64-v3" not in cxx or optimizes != ["-OReleaseFast"] * 3 or
            cpus != [f"-mcpu={CPU}"] * 3 or targets != [TARGET] * 3 or
            len(modules) != len(expected_modules) or any(
                not arg.startswith(prefix) or not arg.endswith(suffix)
                for arg, (prefix, suffix) in zip(modules, expected_modules)
            )):
        raise ValueError(f"{directory} has unexpected build options")
    return artifact, build, sha(manifest)


def read_predicate_receipt(path, *, smoke):
    raw = path.read_bytes()
    summary = json.loads(raw)
    cases = summary["cases"]
    expected = {(kind, width) for kind in ("register", "exact") for width in (8, 16, 32)}
    shapes = {(case["kind"], case["width"]) for case in cases}
    if (summary["schema"] != PREDICATE_SCHEMA or shapes != expected or (smoke and len(cases) != 6) or
            any((case["rounds"] == 0) != smoke or not case["output_sha256"] or
                case["checked_element_types"] != ["u8", "i8"] for case in cases)):
        raise ValueError(f"{path} has incomplete predicate conditions")
    return summary["build"], sha(raw)


def instruction_stat(rows, predicate):
    operations = {}
    for text in rows:
        operation = text.split()[0]
        if predicate(operation):
            vector = VECTOR.search(text)
            label = f"{operation} {vector[1]}mm" if vector else operation
            operations[label] = operations.get(label, 0) + 1
    return operations


def inspect(program, artifact, address, size):
    text = objdump(program, "-d", "-l", "--disassemble-zeroes", f"--start-address={address:#x}",
                   f"--stop-address={address + size:#x}", artifact)
    instructions = []
    listing = []
    origins = set()
    inserts = {"xmm": 0, "m128": 0}
    ip = address
    for line in text.splitlines():
        source = SOURCE.fullmatch(line)
        if source:
            listing.append(f"; {source[1]}")
            if source[2]:
                origins.add(source[2])
        instruction = INSTRUCTION.fullmatch(line)
        if instruction:
            offset = int(instruction[1], 16)
            encoding = bytes.fromhex(instruction[2])
            operation = instruction[3]
            if offset != ip or operation.startswith(("<unknown>", ".byte")):
                raise ValueError(f"{artifact} has an undecoded instruction at {ip:#x}")
            if operation.split()[0] == "vinserti128":
                # Three VEX bytes and the opcode precede the ModR/M byte.
                vex_start = encoding.index(0xC4)
                source_form = "xmm" if encoding[vex_start + 4] >> 6 == 3 else "m128"
                inserts[source_form] += 1
            ip += len(encoding)
            instructions.append(operation)
            listing.append(line)
    if not instructions or ip != address + size or len(origins) != 1:
        raise ValueError(f"{artifact} has incomplete code or ambiguous DWARF provenance at {address:#x}")

    stats = {
        "bytes": size,
        "instructions": len(instructions),
        "shuffle": instruction_stat(instructions, lambda op: op == "vpshufb"),
        "compare": instruction_stat(instructions, lambda op: op.startswith(("vpcmp", "pcmp"))),
        "movmsk": instruction_stat(instructions, lambda op: "movmsk" in op),
        "popcnt": sum(text.split()[0].startswith("popcnt") for text in instructions),
        "vinserti128": inserts,
    }
    return origins.pop(), stats, listing


def audit(program, campaign, directory, measured=None):
    artifact, build, manifest_sha = read_build(directory)
    if measured is not None and (build["executable_sha256"] not in measured or
                                 build != measured[build["executable_sha256"]][0]):
        raise ValueError(f"{artifact} does not match a measured predicate receipt")
    table = objdump(program, "-t", artifact)
    rows = {}
    listings = {}
    predicate = campaign == "predicate"
    element_types = ("i8", "u8") if predicate else ("u8",)
    for symbol in SYMBOL.finditer(table):
        address_text, size_text, name, element_type, lanes, flag = symbol.groups()
        if bool(element_type) != predicate:
            raise ValueError(f"{artifact} is from a different campaign than {campaign}")
        width = int(lanes)
        api = "exact" if (flag == "true") == predicate else "register"
        address, size = int(address_text, 16), int(size_text, 16)
        side, stats, lines = inspect(program, artifact, address, size)
        key = element_type or "u8", width, api, side
        if key in rows:
            raise ValueError(f"{artifact} has duplicate {key} symbols")
        rows[key] = stats
        listings[key] = [f"{address:#x} <{name}> {size} bytes", *lines]
        if side == "current":
            shuffle = "ymm" if width == 32 else "xmm"
            if f"vpshufb {shuffle}" not in stats["shuffle"]:
                raise ValueError(f"{artifact} {name} lacks VPSHUFB {shuffle.upper()}")
            if predicate and (not stats["compare"] or not stats["movmsk"]):
                raise ValueError(f"{artifact} {name} lacks vector comparison or MOVMSK")
            if width == 32 and api == "exact" and stats["vinserti128"]["m128"]:
                raise ValueError(f"{artifact} {name} uses VINSERTI128 with an m128 source")

    expected = {(t, width, api, side) for t in element_types for width in (8, 16, 32)
                for api in ("register", "exact") for side in ("previous", "current")}
    if rows.keys() != expected:
        raise ValueError(f"{artifact} is missing {sorted(expected - rows.keys())}")
    return build, manifest_sha, rows, listings


def summary(operations):
    return ", ".join(f"{name} ×{count}" for name, count in operations.items()) or "0"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--expand", type=Path, nargs="+", default=[], metavar="BUILD_DIR")
    parser.add_argument("--predicate", type=Path, nargs="+", default=[], metavar="BUILD_DIR")
    parser.add_argument("--predicate-smoke", type=Path, metavar="SUMMARY_JSON")
    parser.add_argument("--predicate-measured", type=Path, nargs="+", default=[], metavar="SUMMARY_JSON")
    parser.add_argument("--objdump", default="llvm-objdump")
    parser.add_argument("--report", type=Path, required=True)
    parser.add_argument("--disassembly", type=Path, required=True)
    args = parser.parse_args()
    if not (args.expand or args.predicate):
        parser.error("supply at least one build directory")
    measured = {}
    if args.predicate:
        if args.predicate_smoke is None or len(args.predicate) != len(args.predicate_measured):
            parser.error("predicate auditing requires a smoke receipt and a measured receipt per build")
        smoke_build, smoke_sha = read_predicate_receipt(args.predicate_smoke, smoke=True)
        for path in args.predicate_measured:
            build, digest = read_predicate_receipt(path, smoke=False)
            measured[build["executable_sha256"]] = build, digest
        if (len(measured) != len(args.predicate) or smoke_build["executable_sha256"] not in measured or
                measured[smoke_build["executable_sha256"]][0] != smoke_build):
            raise ValueError("predicate smoke and measured receipts disagree")

    version = objdump(args.objdump, "--version").splitlines()[0]
    report = [
        "# AVX2 byte expand machine code", "",
        f"Zig 0.16.0 linked these `ReleaseFast` ELFs for `{TARGET}` and `{CPU}` using LLVM. "
        f"Disassembly uses {version}.", "",
        "Each symbol calls the public `Block.expand` (register) or `Block.expandLoad` (exact) entry. "
        "The precomputed-mask driver passes mask bits. The predicate driver forms a mask with `Block.gt` "
        "and times `u8` after validating both `u8` and `i8`.", "",
        "DWARF source paths identify the previous and current implementations. Counts list previous / current. "
        "Logical widths are in byte lanes. ELF symbol sizes exclude alignment padding.", "",
        "The audit checks the ModR/M byte of each `VINSERTI128` in the current 32-lane exact symbols.", "",
        f"The full listings give symbol names, source locations and instruction bytes. [{args.disassembly.name}]({args.disassembly.name})", "",
        "To regenerate, pass the build directories containing `expand-compare` and `build.json`.", "",
        "```sh",
        "python3 docs/evidence/expand_load/avx2-codegen.py \\",
        "  --objdump llvm-objdump-21 \\",
        "  --expand FINAL/clang-build FINAL/gcc-build \\",
        "  --predicate PREDICATE_FINAL/clang-build PREDICATE_FINAL/gcc-build \\",
        "  --predicate-smoke PREDICATE_FINAL/clang-smoke/summary.json \\",
        "  --predicate-measured PREDICATE_FINAL/clang-measured/summary.json PREDICATE_FINAL/gcc-measured/summary.json \\",
        "  --report docs/evidence/expand_load/avx2-codegen.md \\",
        "  --disassembly docs/evidence/expand_load/avx2-codegen.asm.gz",
        "```", "",
    ]
    assembly = []
    predicate_artifacts = set()
    for campaign, directories in (("precomputed mask", args.expand), ("predicate", args.predicate)):
        for directory in directories:
            receipts = measured if campaign == "predicate" else None
            build, manifest_sha, rows, listings = audit(args.objdump, campaign, directory, receipts)
            cxx = Path(build["commands"][0][0]).name
            artifact_sha = build["executable_sha256"]
            report.extend([
                f"## {campaign.capitalize()} ({cxx})", "",
                f"- ELF SHA-256 `{artifact_sha}`",
                f"- Build manifest SHA-256 `{manifest_sha}`",
                f"- Previous Zev commit `{build['previous_commit']}`",
                f"- Current Zev base commit `{build['current_head']}`",
                f"- `driver/kernels.zig` SHA-256 `{build['source_sha256']['driver/kernels.zig']}`",
                f"- Current `ops/expand_x86.zig` SHA-256 `{build['source_sha256']['zev-current/src/ops/expand_x86.zig']}`",
            ])
            if receipts is not None:
                predicate_artifacts.add(artifact_sha)
                report.append(f"- Measured summary SHA-256 `{receipts[artifact_sha][1]}`")
                if artifact_sha == smoke_build["executable_sha256"]:
                    report.append(f"- Six-condition smoke summary SHA-256 `{smoke_sha}`")
            inserts = []
            for t in sorted({key[0] for key in rows}):
                counts = rows[t, 32, "exact", "current"]["vinserti128"]
                inserts.append(f"`{t}` with {counts['xmm']} XMM and {counts['m128']} m128")
            report.append(f"- Current 32-lane exact `VINSERTI128` sources ({', '.join(inserts)})")
            report.extend([
                "",
                "| Element | Lanes | API | Bytes | Instructions | VPSHUFB | Vector compares | MOVMSK | POPCNT |",
                "| --- | ---: | --- | ---: | ---: | --- | --- | --- | ---: |",
            ])
            assembly.append(f"# {campaign} / {cxx} / ELF SHA-256 {artifact_sha}")
            assembly.append(f"# Build manifest SHA-256 {manifest_sha}")
            for t, width, api, side in sorted(rows):
                if side != "current":
                    continue
                order = [rows[t, width, api, version] for version in ("previous", "current")]
                cells = [t, str(width), api]
                for field in ("bytes", "instructions", "shuffle", "compare", "movmsk", "popcnt"):
                    cells.append(" / ".join(summary(stats[field]) if isinstance(stats[field], dict) else str(stats[field])
                                            for stats in order))
                report.append("| " + " | ".join(cells) + " |")
                for version in ("previous", "current"):
                    assembly.extend([f"\n# {t} {width} {api} {version}", *listings[t, width, api, version]])
            report.append("")
            assembly.append("")

    if predicate_artifacts != measured.keys():
        raise ValueError("predicate builds and measured receipts cover different ELFs")
    args.report.write_text("\n".join(report), encoding="utf-8")
    with args.disassembly.open("wb") as target, gzip.GzipFile(filename="", fileobj=target, mode="wb", mtime=0) as stream:
        stream.write("\n".join(assembly).encode())


if __name__ == "__main__":
    main()
