import re
import os
import subprocess
from .disassembly import program


def verify(functions, addresses, features, os_name, clang=None):
    clang = clang or program("clang", "/usr/bin/clang")
    lines = [".text"]
    count = 0
    for address in addresses:
        for instruction in functions[address].instructions:
            text = instruction.text.split(";")[0].strip()
            if "<unknown>" in text or text.startswith("."):
                raise RuntimeError(f"unverified ARM instruction: {instruction.text}")
            text = re.sub(r"\s*<[^>]*>", "", text)
            mnemonic = text.split()[0]
            if mnemonic in {"adr", "adrp"}:
                text = re.sub(r"(?:0x)?[0-9a-fA-F]+\s*$", "0", text)
            elif mnemonic in {"b", "bl", "cbz", "cbnz", "tbz", "tbnz"} or mnemonic.startswith("b."):
                text = re.sub(r"(?:0x)?[0-9a-fA-F]+\s*$", "0f", text)
            elif mnemonic in {"ldr", "ldrsw", "prfm"} and "[" not in text:
                text = re.sub(r"(?:0x)?[0-9a-fA-F]+\s*$", "0f", text)
            lines.append(text)
            lines.append("0:")
            count += 1
    triple = "arm64-apple-macos" if os_name == "macos" else "aarch64-linux-gnu"
    argv = [clang, "-cc1as", "-triple", triple, "-target-cpu", "generic", "-filetype", "obj", "-o", os.devnull]
    for feature in features: argv.extend(["-target-feature", "+" + feature])
    result = subprocess.run([*argv, "-"], input="\n".join(lines) + "\n", text=True, capture_output=True)
    if result.returncode:
        raise RuntimeError("ARM instruction feature audit failed:\n" + result.stderr[:8000])
    return count
