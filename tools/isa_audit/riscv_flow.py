"""Resolve RISC-V direct transfers from bytes, including relaxed/long calls."""


def signed(value, bits):
    sign = 1 << (bits - 1)
    return (value ^ sign) - sign


def jump_offset(word):
    return signed(((word >> 31) << 20) | (((word >> 21) & 0x3ff) << 1)
                  | (((word >> 20) & 1) << 11) | (((word >> 12) & 0xff) << 12), 21)


def branch_offset(word):
    return signed(((word >> 31) << 12) | (((word >> 25) & 0x3f) << 5)
                  | (((word >> 8) & 0xf) << 1) | (((word >> 7) & 1) << 11), 13)


def compressed_jump(word):
    return signed((((word >> 12) & 1) << 11) | (((word >> 11) & 1) << 4)
                  | (((word >> 9) & 3) << 8) | (((word >> 8) & 1) << 10)
                  | (((word >> 7) & 1) << 6) | (((word >> 6) & 1) << 7)
                  | (((word >> 3) & 7) << 1) | (((word >> 2) & 1) << 5), 12)


def targets(function):
    result = set()
    previous = None
    for instruction in function.instructions:
        raw = instruction.raw
        word = int.from_bytes(raw, "little")
        if len(raw) == 4:
            opcode = word & 0x7f
            if opcode == 0x6f:
                result.add(instruction.address + jump_offset(word))
            elif opcode == 0x63:
                result.add(instruction.address + branch_offset(word))
            elif opcode == 0x67 and (word >> 12) & 7 == 0 and previous is not None and previous.address + len(previous.raw) == instruction.address:
                base_word = int.from_bytes(previous.raw, "little")
                if len(previous.raw) == 4 and base_word & 0x7f == 0x17 and (base_word >> 7) & 31 == (word >> 15) & 31:
                    base = previous.address + signed(base_word & 0xfffff000, 32)
                    result.add((base + signed(word >> 20, 12)) & ~1)
        elif len(raw) == 2:
            if word & 3 == 1 and word >> 13 == 5:
                result.add(instruction.address + compressed_jump(word))
            elif word & 0xf07f in (0x8002, 0x9002) and previous is not None and previous.address + len(previous.raw) == instruction.address:
                base_word = int.from_bytes(previous.raw, "little")
                if len(previous.raw) == 4 and base_word & 0x7f == 0x17 and (base_word >> 7) & 31 == (word >> 7) & 31:
                    result.add((previous.address + signed(base_word & 0xfffff000, 32)) & ~1)
            elif word & 3 == 1 and word >> 13 in (6, 7):
                offset = signed((((word >> 12) & 1) << 8) | (((word >> 10) & 3) << 3)
                                | (((word >> 5) & 3) << 6) | (((word >> 3) & 3) << 1)
                                | (((word >> 2) & 1) << 5), 9)
                result.add(instruction.address + offset)
        previous = instruction
    return result
