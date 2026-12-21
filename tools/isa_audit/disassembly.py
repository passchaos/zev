from dataclasses import dataclass, field
import re
import shutil
import subprocess


@dataclass
class Instruction:
    address: int
    raw: bytes
    text: str


@dataclass
class Function:
    address: int
    names: set = field(default_factory=set)
    instructions: list = field(default_factory=list)


def program(name, fallback=None):
    found = shutil.which(name)
    if found:
        return found
    if fallback:
        from pathlib import Path
        if Path(fallback).is_file():
            return fallback
    raise RuntimeError(f"required audit program is missing: {name}")


def disassemble(path, objdump=None):
    objdump = objdump or program("llvm-objdump", "/Library/Developer/CommandLineTools/usr/bin/llvm-objdump")
    result = subprocess.run([objdump, "-d", str(path)], text=True, capture_output=True, check=True)
    functions = {}
    current = None
    for line in result.stdout.splitlines():
        label = re.match(r"^([0-9a-fA-F]+) <(.+)>:$", line)
        if label:
            address = int(label[1], 16)
            current = functions.setdefault(address, Function(address))
            current.names.add(label[2].lstrip("_"))
            continue
        instruction = re.match(r"^\s*([0-9a-fA-F]+):\s+((?:[0-9a-fA-F]{2}\s+){1,15})(\S.*)$", line)
        if instruction:
            raw = bytes.fromhex(instruction[2])
            text = instruction[3]
        else:
            instruction = re.match(r"^\s*([0-9a-fA-F]+):\s+([0-9a-fA-F]{8})\s+(\S.*)$", line)
            if not instruction:
                continue
            raw = int(instruction[2], 16).to_bytes(4, "little")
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
        raise RuntimeError(f"no executable instructions decoded from {path}")
    # Object files can label an exported entry with an ltmp alias. Preserve every
    # function alias from the symbol table instead of trusting the displayed name.
    table = subprocess.run([objdump, "-t", str(path)], text=True, capture_output=True, check=True).stdout
    for line in table.splitlines():
        symbol = re.match(r"^([0-9a-fA-F]+)\s+.*?\bF\b\s+\S+\s+(.+)$", line)
        if not symbol:
            continue
        address = int(symbol[1], 16)
        name = re.sub(r"^[0-9a-fA-F]{8,16}\s+", "", symbol[2]).lstrip("_")
        if address in functions:
            functions[address].names.add(name)
    return functions


def edges(functions, architecture):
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
        text = re.sub(r"\s*<[^>]*>", "", line.text.split(";")[0])
        text = re.sub(r"#?-?0x[0-9a-fA-F]+|#-?[0-9]+", "IMM", text)
        result.append(" ".join(text.split()))
    while result and result[-1] == "nop": result.pop()
    return tuple(result)
