"""Check RISC-V disassembly with the stock LLVM assembler and encoded RVV CSRs."""
import os
import re
import subprocess


VECTOR_CSRS = {0x008, 0x009, 0x00a, 0x00f, 0xc20, 0xc21, 0xc22}


def verify(functions, addresses, features, zig="zig"):
    vector = any(name == "v" or name.startswith("zve") for name in features)
    lines = [".text"]
    count = 0
    for address in addresses:
        for instruction in functions[address].instructions:
            raw = instruction.raw
            if len(raw) not in (2, 4):
                raise RuntimeError("unverified RISC-V instruction length")
            if len(raw) == 4:
                word = int.from_bytes(raw, "little")
                opcode = word & 0x7f
                vector_memory = opcode in (0x07, 0x27) and (word >> 12) & 7 in (0, 5, 6, 7)
                if (opcode == 0x57 or vector_memory) and not vector:
                    raise RuntimeError("encoded RVV instruction requires vector state")
                if opcode == 0x73 and (word >> 12) & 7 and word >> 20 in VECTOR_CSRS and not vector:
                    raise RuntimeError("encoded RVV CSR requires vector state")
            text = instruction.text.split("#")[0].strip()
            if "<unknown>" in text or text.startswith("."):
                raise RuntimeError("unverified RISC-V instruction: " + instruction.text)
            text = re.sub(r"\s*<[^>]*>", "", text)
            mnemonic = text.split()[0]
            if mnemonic in {"j", "jal", "beq", "bne", "blt", "bge", "bltu", "bgeu",
                            "beqz", "bnez", "blez", "bgez", "bltz", "bgtz", "ble", "bgt", "bleu", "bgtu"}:
                text = re.sub(r"(?:0x)?[0-9a-fA-F]+\s*$", "0f", text)
            lines.extend([text, "0:"])
            count += 1
    command = [zig, "cc", "-cc1as", "-triple", "riscv64-linux-gnu", "-target-cpu",
               "generic-rv64", "-filetype", "obj", "-o", os.devnull]
    for feature in features:
        command.extend(["-target-feature", "+" + feature])
    result = subprocess.run([*command, "-"], input="\n".join(lines) + "\n", text=True,
                            capture_output=True, timeout=60)
    if result.returncode:
        raise RuntimeError("RISC-V instruction feature audit failed:\n" + result.stderr[:8000])
    return count
