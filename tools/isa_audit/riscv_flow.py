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


def add_immediate(instruction):
    word = int.from_bytes(instruction.raw, "little")
    if len(instruction.raw) == 4 and word & 0x707f == 0x13:
        return (word >> 7) & 31, (word >> 15) & 31, signed(word >> 20, 12)
    if len(instruction.raw) == 2 and word & 0xe003 == 1:
        register = (word >> 7) & 31
        return register, register, signed(((word >> 12) & 1) << 5 | (word >> 2) & 31, 6)
    return None


def indirect_target(instruction, predecessors, section, register, offset):
    if register == 0:
        return offset & 0xfffffffffffffffe
    previous = predecessors.get((section, instruction.address))
    if previous is None:
        return None
    adjustment = add_immediate(previous)
    if adjustment is not None and adjustment[0] == register:
        earlier = predecessors.get((section, previous.address))
        if earlier is None:
            return None
        _, register, amount = adjustment
        offset += amount
        previous = earlier
    word = int.from_bytes(previous.raw, "little")
    if register and len(previous.raw) == 4 and word & 0x7f == 0x17 and (word >> 7) & 31 == register:
        return (previous.address + signed(word & 0xfffff000, 32) + offset) & 0xfffffffffffffffe
    return None


def transfers(function, predecessors):
    for instruction in function.instructions:
        raw = instruction.raw
        word = int.from_bytes(raw, "little")
        target = None
        if len(raw) == 4:
            opcode = word & 0x7f
            if opcode == 0x6f:
                target = instruction.address + jump_offset(word)
            elif opcode == 0x63:
                target = instruction.address + branch_offset(word)
            elif word & 0x707f == 0x67:
                target = indirect_target(instruction, predecessors, function.section, (word >> 15) & 31, signed(word >> 20, 12))
        elif len(raw) == 2:
            if word & 3 == 1 and word >> 13 == 5:
                target = instruction.address + compressed_jump(word)
            elif word & 0xf07f in (0x8002, 0x9002) and (word >> 7) & 31:
                target = indirect_target(instruction, predecessors, function.section, (word >> 7) & 31, 0)
            elif word & 3 == 1 and word >> 13 in (6, 7):
                offset = signed((((word >> 12) & 1) << 8) | (((word >> 10) & 3) << 3)
                                | (((word >> 5) & 3) << 6) | (((word >> 3) & 3) << 1)
                                | (((word >> 2) & 1) << 5), 9)
                target = instruction.address + offset
        if target is not None:
            yield instruction.address, target


def falls_through(instruction):
    word = int.from_bytes(instruction.raw, "little")
    if len(instruction.raw) == 4:
        opcode = word & 0x707f
        return not (word & 0xf80 == 0 and (word & 0x7f == 0x6f or opcode == 0x67))
    if len(instruction.raw) == 2:
        return not (word & 0xe003 == 0xa001 or word & 0xf07f == 0x8002)
    return True


def edges(functions, abi_entries):
    """Return the explicit attribution graph and the full executable graph."""
    owners = {}
    predecessors = {}
    for address, function in functions.items():
        for instruction in function.instructions:
            if owners.setdefault(instruction.address, address) != address:
                raise RuntimeError(f"overlapping RISC-V instruction attribution at {instruction.address:#x}")
            predecessors[function.section, instruction.address + len(instruction.raw)] = instruction
    abi_ends = {address: functions[address].end or
                max((line.address + len(line.raw) for line in functions[address].instructions), default=address)
                for address in abi_entries}
    explicit = {address: set() for address in functions}
    fallthrough = {}
    for address, function in functions.items():
        for origin, target in transfers(function, predecessors):
            owner = owners.get(target)
            if owner is None:
                raise RuntimeError(f"RISC-V transfer at {origin:#x} targets {target:#x} without a decoded instruction")
            if any(start < target < end and not start <= origin < end for start, end in abi_ends.items()):
                raise RuntimeError(f"RISC-V transfer at {origin:#x} targets the interior of an ABI entry at {target:#x}")
            if owner != address:
                explicit[address].add(owner)
        if function.instructions:
            last = function.instructions[-1]
            target = last.address + len(last.raw)
            owner = owners.get(target)
            if (owner is not None and owner != address and functions[owner].section == function.section
                    and falls_through(last)):
                if target in abi_ends:
                    raise RuntimeError(f"RISC-V fallthrough at {last.address:#x} enters an ABI entry at {target:#x}")
                fallthrough[address] = owner
    reachable = dict(explicit)
    for address, successor in fallthrough.items():
        reachable[address] = explicit[address] | {successor}
    return explicit, reachable
