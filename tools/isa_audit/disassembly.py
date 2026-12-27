from dataclasses import dataclass, field
import re
import shutil
import subprocess
from pathlib import Path


@dataclass
class Instruction:
    address: int
    raw: bytes
    text: str
    relocated: bool = False
    branch_relocation: str | None = None


@dataclass
class Function:
    address: int
    names: set = field(default_factory=set)
    instructions: list = field(default_factory=list)
    end: int | None = None
    section: str = ""
    data_ranges: list = field(default_factory=list)
    nonreturning: bool = False


def program(name, fallback=None):
    found = shutil.which(name)
    if found:
        return found
    if name == "llvm-objdump":
        for versioned in ("llvm-objdump-20", "llvm-objdump-19", "llvm-objdump-18", "llvm-objdump-17", "llvm-objdump-16"):
            found = shutil.which(versioned)
            if found:
                return found
        for path in ("/usr/lib/llvm-18/bin/llvm-objdump", "/Library/Developer/CommandLineTools/usr/bin/llvm-objdump"):
            if Path(path).is_file():
                return path
    if fallback and Path(fallback).is_file():
        return fallback
    raise RuntimeError(f"required audit program is missing: {name}")


def disassemble(path, objdump=None):
    objdump = program(objdump or "llvm-objdump", "/Library/Developer/CommandLineTools/usr/bin/llvm-objdump")
    with Path(path).open("rb") as file:
        header = file.read(20)
    relocatable = header[:4] == b"\x7fELF" and int.from_bytes(header[16:18], "little" if header[5] == 1 else "big") == 1
    images = {}
    flags = ["-dr", "--disassemble-zeroes"]
    if header[:6] == b"\x7fELF\x02\x01":
        from .sections import sections
        _, mappings, _ = sections(Path(path).read_bytes())
        images = {name: (address, raw) for name, (address, _, _, raw) in mappings.items()}
        # Zig's self-hosted lazy code can be an OBJECT symbol in executable
        # sections. -d renders it as hex/ASCII; -D decodes those bytes, while
        # explicit section selection keeps all non-executable data excluded.
        flags = ["-Dr", "--disassemble-zeroes"]
        for name, (_, _, attributes, _) in mappings.items():
            if attributes[1] & 4:
                flags.extend(["--section", name])
    result = subprocess.run([objdump, *flags, str(path)], text=True, capture_output=True, check=True)
    table = subprocess.run([objdump, "-t", str(path)], text=True, capture_output=True, check=True).stdout
    return parse_disassembly(result.stdout, table, relocatable=relocatable, images=images)


def parse_disassembly(output, table, relocatable=False, images=None):
    functions = {}
    current = None
    section = ""
    for line in output.splitlines():
        heading = re.match(r"^Disassembly of section (.+):$", line)
        if heading:
            section = heading[1]
            current = None
            continue
        label = re.match(r"^([0-9a-fA-F]+) <(.+)>:$", line)
        if label:
            address = int(label[1], 16)
            key = (section, address) if relocatable else address
            current = functions.setdefault(key, Function(address))
            if current.section and current.section != section:
                raise RuntimeError("overlapping executable section addresses require separate attribution")
            current.section = section
            current.names.add(label[2].lstrip("_"))
            continue
        relocation = re.match(r"^\s*([0-9a-fA-F]+):\s+(R_[A-Z0-9_]+)\b(?:\s+(.+))?$", line)
        if relocation and current is not None:
            address = int(relocation[1], 16)
            for instruction in reversed(current.instructions):
                if instruction.address <= address < instruction.address + len(instruction.raw):
                    instruction.relocated = True
                    code = instruction.raw
                    rel32 = (len(code) == 5 and code[0] in (0xe8, 0xe9) or
                             len(code) == 6 and code[0] == 0x0f and code[1] & 0xf0 == 0x80)
                    if (relocatable and rel32 and relocation[2] in {"R_X86_64_PC32", "R_X86_64_PLT32"} and
                            address == instruction.address + len(code) - 4):
                        instruction.branch_relocation = relocation[3]
                    break
            continue
        instruction = re.match(r"^\s*([0-9a-fA-F]+):\s+((?:[0-9a-fA-F]{2}\s+){1,15})(\S.*)$", line)
        if instruction:
            raw = bytes.fromhex(instruction[2])
            text = instruction[3]
        else:
            instruction = re.match(r"^\s*([0-9a-fA-F]+):\s+([0-9a-fA-F]{8}|[0-9a-fA-F]{4})\s+(\S.*)$", line)
            if not instruction:
                continue
            raw = int(instruction[2], 16).to_bytes(len(instruction[2]) // 2, "little")
            text = instruction[3]
        if current is None:
            raise RuntimeError(f"unattributed executable instruction: {line}")
        address = int(instruction[1], 16)
        if current.instructions and current.instructions[-1].text.strip() in {"lock", "rep", "repne", "data16", "rex64"}:
            prefix = current.instructions[-1]
            if prefix.address + len(prefix.raw) == address:
                current.instructions[-1] = Instruction(prefix.address, prefix.raw + raw, prefix.text + " " + text)
                continue
        current.instructions.append(Instruction(address, raw, text))
    if not functions or not any(f.instructions for f in functions.values()):
        raise RuntimeError("no executable instructions decoded from the supplied disassembly")
    # Object files can label an exported entry with an ltmp alias. Preserve every
    # function alias from the symbol table instead of trusting the displayed name.
    for line in table.splitlines():
        bounded = re.match(r"^([0-9a-fA-F]+)\s+.*?\b([FO])\b\s+(\S+)\s+([0-9a-fA-F]+)\s+(.+)$", line)
        if bounded and bounded[2] == "O" and not bounded[5].lstrip("_").startswith("lazy_code_"):
            bounded = None
        if bounded:
            address, size = int(bounded[1], 16), int(bounded[4], 16)
            key = (bounded[3], address) if relocatable else address
            if key in functions and size:
                function = functions[key]
                end = address + size
                if function.section != bounded[3] or (function.end is not None and function.end != end):
                    raise RuntimeError("inconsistent ELF function extent")
                function.end = end
        symbol = re.match(r"^([0-9a-fA-F]+)\s+.*?\bF\b\s+(\S+)\s+(.+)$", line)
        if not symbol:
            continue
        if symbol[2].startswith("*"):
            continue
        address = int(symbol[1], 16)
        name = re.sub(r"^[0-9a-fA-F]{8,16}\s+", "", symbol[3]).lstrip("_")
        key = (symbol[2], address) if relocatable else address
        if key in functions:
            functions[key].names.add(name)
    if images and not relocatable:
        from .elf_tables import remove_tables
        remove_tables(functions, images)
    local_traps = set()
    relocated_targets = {}
    if relocatable and any(line.branch_relocation for f in functions.values() for line in f.instructions):
        from .elf_tables import relocated_branches
        relocated_targets, local_traps = relocated_branches(functions, table)
    gaps = [(function.section, *span) for function in functions.values() for span in function.data_ranges]
    ordered = sorted(functions.values(), key=lambda f: (f.section, f.address))
    for i, function in enumerate(ordered):
        if function.end is None:
            continue
        kept = [line for line in function.instructions if line.address < function.end]
        if not kept or any(line.address + len(line.raw) > function.end for line in kept):
            raise RuntimeError(f"ELF function extent splits an instruction: {sorted(function.names)} {function.address:x}..{function.end:x}")
        discarded = [line for line in function.instructions if line.address >= function.end]
        if not discarded:
            continue
        terminal = kept[-1].text.split()[0]
        # A sized ELF function may be followed by linker allocation bytes rather
        # than NOPs. Exclude them only after an explicit non-fallthrough exit.
        # Otherwise retain the old conservative instruction checks.
        trapped_call = kept[-1].raw[:1] == b"\xe8" and kept[-1].branch_relocation in local_traps
        if not (function.nonreturning or trapped_call or
                terminal.startswith("ret") or terminal in {"jmp", "jmpq", "ud2", "int3", "hlt"}):
            function.end = None
            continue
        function.instructions = kept
        gap_end = max(line.address + len(line.raw) for line in discarded)
        if i + 1 < len(ordered) and ordered[i + 1].section == function.section:
            gap_end = ordered[i + 1].address
        gaps.append((function.section, function.end, gap_end))
    for function in functions.values():
        for line in function.instructions:
            if relocatable and line.relocated:
                destination = relocated_targets.get(line.branch_relocation)
            else:
                mnemonic = line.text.split()[0]
                if not mnemonic.startswith(("j", "call")):
                    continue
                target = re.search(r"(?:0x)?([0-9a-fA-F]+)\s+<", line.text)
                destination = (function.section, int(target[1], 16)) if target else None
            if destination is None:
                continue
            segment, address = destination
            if any(section == segment and start <= address < end for section, start, end in gaps):
                raise RuntimeError(f"direct control flow enters non-function bytes: {sorted(function.names)} at {line.address:x} target {address:x}")
    return functions


def edges(functions, architecture, *, abi_entries=()):
    if architecture == "riscv64":
        from . import riscv_flow
        return riscv_flow.edges(functions, abi_entries)[1]
    graph = {address: set() for address in functions}
    for address, function in functions.items():
        for instruction in function.instructions:
            mnemonic = instruction.text.split()[0]
            is_branch = (mnemonic.startswith("j") or mnemonic.startswith("call")) if architecture == "x86_64" else (
                mnemonic in {"b", "bl", "cbz", "cbnz", "tbz", "tbnz"} or mnemonic.startswith("b."))
            if not is_branch:
                continue
            target = re.search(r"(?:0x)?([0-9a-fA-F]+)\s+<", instruction.text)
            if target:
                callee = int(target[1], 16)
                if callee in functions and callee != address:
                    graph[address].add(callee)
    return graph


def closure(graph, roots, boundaries=()):
    result = set()
    pending = list(roots)
    while pending:
        node = pending.pop()
        if node in result:
            continue
        result.add(node)
        pending.extend(callee for callee in graph[node] if callee not in boundaries)
    return result


def normalized(function, architecture):
    """Preserve opcode/register shapes while ignoring link-time address fixups."""
    if architecture == "x86_64":
        from .x86 import decode
        from iced_x86 import Mnemonic
        result = []
        for line in function.instructions:
            instruction = decode(line)
            result.append((instruction.code, tuple((instruction.op_kind(i), instruction.op_register(i)) for i in range(instruction.op_count)),
                           instruction.memory_base, instruction.memory_index, instruction.memory_index_scale))
        while result and decode(function.instructions[len(result) - 1]).mnemonic in {Mnemonic.NOP, Mnemonic.INT3}:
            result.pop()
        return tuple(result)
    result = []
    for line in function.instructions:
        if architecture == "riscv64" and len(line.raw) == 4:
            word = int.from_bytes(line.raw, "little")
            opcode, funct3 = word & 0x7f, (word >> 12) & 7
            # Link-time low relocations change ADDI's mv/li aliases and JALR's
            # omitted zero offset. Preserve the encoded registers and operation
            # while treating the address immediate like other link fixups.
            if opcode in (0x13, 0x67) and funct3 == 0:
                result.append(("addi" if opcode == 0x13 else "jalr", (word >> 7) & 31, (word >> 15) & 31, "IMM"))
                continue
        text = re.sub(r"\s*<[^>]*>", "", line.text.split(";")[0])
        text = re.sub(r"#?-?0x[0-9a-fA-F]+|#-?[0-9]+", "IMM", text)
        if architecture == "riscv64":
            text = re.sub(r"(?<![\w])[-+]?\d+(?![\w])", "IMM", text)
        result.append(" ".join(text.split()))
    while result and result[-1] == "nop": result.pop()
    return tuple(result)
