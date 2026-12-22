import re
from capstone import Cs, CS_ARCH_ARM64, CS_MODE_ARM, CS_OP_IMM, CS_OP_MEM, CS_OP_REG
from capstone.arm64 import ARM64_SFT_LSL
from .flow import Edge, add, constant, merge, value

DECODER = Cs(CS_ARCH_ARM64, CS_MODE_ARM)
DECODER.detail = True


def register(name):
    name = {"fp": "x29", "lr": "x30", "wsp": "sp", "wzr": "xzr"}.get(name, name)
    return "x" + name[1:] if name.startswith("w") else name


def name(decoded, operand):
    return register(decoded.reg_name(operand.reg))


def address(decoded, operand, state):
    base = state.registers.get(register(decoded.reg_name(operand.mem.base)))
    index = constant(0) if operand.mem.index == 0 else state.registers.get(register(decoded.reg_name(operand.mem.index)))
    scale = 1 << operand.shift.value
    return add(base, index, scale, operand.mem.disp)


def operand(decoded, item, state):
    if item.type == CS_OP_IMM:
        return constant(item.imm << item.shift.value)
    if item.type == CS_OP_REG:
        key = name(decoded, item)
        data = constant(0) if key == "xzr" else state.registers.get(key)
        if decoded.reg_name(item.reg).startswith("w"):
            data = None if data is None or data[0] != "constant" else value("constant", [n & 0xffffffff for n in data[1]])
        if item.shift.value:
            data = None if item.shift.type != ARM64_SFT_LSL or data is None or data[0] != "constant" else value("constant", [n << item.shift.value for n in data[1]])
        return data
    return None


def store(decoded, item, data, state):
    if decoded.reg_name(item.reg).startswith("w"):
        data = None if data is None or data[0] != "constant" else value("constant", [n & 0xffffffff for n in data[1]])
    state.set(name(decoded, item), data)


def step(line, state, slots):
    decoded = list(DECODER.disasm(line.raw, line.address))
    if len(decoded) != 1 or decoded[0].size != len(line.raw):
        raise RuntimeError("unverified ARM hot-path encoding")
    decoded = decoded[0]
    operation = decoded.mnemonic
    items = decoded.operands
    if operation in {"svc", "hvc", "smc", "mrs", "msr", "dmb", "dsb", "isb", "brk", "hlt"} or operation.startswith(("ldax", "ldxr", "stlx", "stxr", "cas", "ldadd", "swp", "ldar", "stlr")):
        raise RuntimeError("probe, atomic or system instruction in hot path")
    if operation in {"br", "blr"}:
        return Edge("indirect_tail" if operation == "br" else "indirect_call", entry=operand(decoded, items[0], state))
    if operation == "ret":
        return Edge("return")
    if operation in {"b", "bl", "cbz", "cbnz", "tbz", "tbnz"} or operation.startswith("b."):
        target = next((item.imm for item in reversed(items) if item.type == CS_OP_IMM), None)
        kind = "branch" if operation == "b" else "call" if operation == "bl" else "conditional"
        return Edge(kind, target)
    if operation == "mov":
        store(decoded, items[0], operand(decoded, items[1], state), state)
    elif operation == "movk":
        target = name(decoded, items[0])
        old = state.registers.get(target)
        shift = items[1].shift.value
        data = None if old is None or old[0] != "constant" else value("constant", [(n & ~(0xffff << shift)) | (items[1].imm << shift) for n in old[1]])
        state.set(target, data)
    elif operation in {"add", "sub"}:
        source = operand(decoded, items[2], state)
        if operation == "sub" and source is not None and source[0] == "constant":
            source = value("constant", [-n for n in source[1]])
        store(decoded, items[0], add(operand(decoded, items[1], state), source), state)
    elif operation == "csel":
        store(decoded, items[0], merge(operand(decoded, items[1], state), operand(decoded, items[2], state)), state)
    elif operation == "cset":
        state.set(name(decoded, items[0]), value("constant", [0, 1]))
    elif operation in {"ldr", "ldur", "ldp", "str", "stur", "stp"}:
        memory = next(item for item in items if item.type == CS_OP_MEM)
        location = address(decoded, memory, state)
        pair = operation in {"ldp", "stp"}
        registers = items[:2] if pair else items[:1]
        for index, item in enumerate(registers):
            position = add(location, constant(index * 8))
            if operation.startswith("ld"):
                width = 4 if decoded.reg_name(item.reg).startswith("w") else 8
                store(decoded, item, state.read(position, slots, width), state)
            else:
                width = 4 if decoded.reg_name(item.reg).startswith("w") else 8
                state.store(position, operand(decoded, item, state), width)
        if decoded.writeback:
            delta = items[-1].imm if items[-1].type == CS_OP_IMM else memory.mem.disp
            base = register(decoded.reg_name(memory.mem.base))
            state.set(base, add(state.registers.get(base), constant(delta)))
    else:
        _, written = decoded.regs_access()
        for item in written:
            state.set(register(decoded.reg_name(item)), None)
        if any(item.type == CS_OP_MEM for item in items):
            raise RuntimeError("unverified memory operation in hot path")
    return Edge()
