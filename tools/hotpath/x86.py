from iced_x86 import FlowControl, InstructionInfoFactory, MemorySizeExt, Mnemonic, OpAccess, OpKind, Register, RegisterExt
from isa_audit.x86 import decode
from .flow import Edge, add, constant, merge, value

FACTORY = InstructionInfoFactory()
IMMEDIATES = {OpKind.IMMEDIATE8, OpKind.IMMEDIATE16, OpKind.IMMEDIATE32, OpKind.IMMEDIATE64,
              OpKind.IMMEDIATE8TO16, OpKind.IMMEDIATE8TO32, OpKind.IMMEDIATE8TO64, OpKind.IMMEDIATE32TO64}
WRITES = {OpAccess.WRITE, OpAccess.COND_WRITE, OpAccess.READ_WRITE, OpAccess.READ_COND_WRITE}


def register(number):
    names = {v: k.lower() for k, v in vars(Register).items() if k.isupper()}
    return names[RegisterExt.full_register(number)]


def address(instruction, state):
    base = constant(0) if instruction.memory_base == Register.NONE else state.registers.get(register(instruction.memory_base))
    index = constant(0) if instruction.memory_index == Register.NONE else state.registers.get(register(instruction.memory_index))
    displacement = instruction.memory_displacement
    if displacement >= 1 << 63:
        displacement -= 1 << 64
    return add(base, index, instruction.memory_index_scale, displacement)


def operand(instruction, index, state, slots):
    kind = instruction.op_kind(index)
    if kind == OpKind.REGISTER:
        target = instruction.op_register(index)
        data = state.registers.get(register(target))
        width = RegisterExt.size(target)
        if width < 8:
            return None if data is None or data[0] != "constant" else value("constant", [n & ((1 << (width * 8)) - 1) for n in data[1]])
        return data
    if kind == OpKind.MEMORY:
        return state.read(address(instruction, state), slots, MemorySizeExt.size(instruction.memory_size))
    if kind in IMMEDIATES:
        return constant(instruction.immediate(index))
    return None


def store(instruction, data, state):
    if instruction.op0_kind == OpKind.MEMORY:
        state.store(address(instruction, state), data, MemorySizeExt.size(instruction.memory_size))
        return
    if instruction.op0_kind != OpKind.REGISTER:
        raise RuntimeError("unsupported hot-path write operand")
    target = instruction.op0_register
    key = register(target)
    width = RegisterExt.size(target)
    if width < 8:
        if data is None or data[0] != "constant":
            data = None
        elif width == 4:
            data = value("constant", [n & 0xffffffff for n in data[1]])
        else:
            previous = state.registers.get(key)
            if previous is None or previous[0] != "constant":
                data = None
            else:
                mask = (1 << (width * 8)) - 1
                data = value("constant", [(a & ~mask) | (b & mask) for a in previous[1] for b in data[1]])
    state.set(key, data)


def step(line, state, slots):
    instruction = decode(line)
    operation = line.text.split()[0].lower()
    if instruction.has_lock_prefix or operation in {"cpuid", "xgetbv", "xsetbv", "rdtsc", "rdtscp", "syscall", "sysenter", "cmpxchg", "cmpxchg8b", "cmpxchg16b", "xadd", "mfence", "sfence", "lfence"}:
        raise RuntimeError("probe, atomic or system instruction in hot path")
    flow = instruction.flow_control
    if flow in {FlowControl.INDIRECT_CALL, FlowControl.INDIRECT_BRANCH}:
        target = operand(instruction, 0, state, slots)
        return Edge("indirect_call" if flow == FlowControl.INDIRECT_CALL else "indirect_tail", entry=target)
    if flow == FlowControl.RETURN:
        return Edge("return")
    if flow in {FlowControl.CALL, FlowControl.CONDITIONAL_BRANCH, FlowControl.UNCONDITIONAL_BRANCH}:
        return Edge({FlowControl.CALL: "call", FlowControl.CONDITIONAL_BRANCH: "conditional", FlowControl.UNCONDITIONAL_BRANCH: "branch"}[flow], instruction.near_branch_target)
    if flow != FlowControl.NEXT:
        raise RuntimeError("exception or unsupported instruction in hot path")
    mnemonic = instruction.mnemonic
    if mnemonic == Mnemonic.MOV:
        store(instruction, operand(instruction, 1, state, slots), state)
    elif mnemonic == Mnemonic.LEA:
        store(instruction, address(instruction, state), state)
    elif mnemonic == Mnemonic.XOR and instruction.op0_kind == instruction.op1_kind == OpKind.REGISTER and instruction.op0_register == instruction.op1_register:
        store(instruction, constant(0), state)
    elif operation.startswith("set"):
        store(instruction, value("constant", [0, 1]), state)
    elif operation.startswith("cmov"):
        store(instruction, merge(operand(instruction, 0, state, slots), operand(instruction, 1, state, slots)), state)
    elif mnemonic in {Mnemonic.ADD, Mnemonic.SUB}:
        source = operand(instruction, 1, state, slots)
        if mnemonic == Mnemonic.SUB and source is not None and source[0] == "constant":
            source = value("constant", [-n for n in source[1]])
        store(instruction, add(operand(instruction, 0, state, slots), source), state)
    elif mnemonic == Mnemonic.PUSH:
        source = operand(instruction, 0, state, slots)
        location = add(state.registers.get("rsp"), constant(-8))
        state.set("rsp", location)
        state.store(location, source)
    elif mnemonic == Mnemonic.POP:
        location = state.registers.get("rsp")
        store(instruction, state.read(location, slots), state)
        state.set("rsp", add(location, constant(8)))
    else:
        for used in FACTORY.info(instruction).used_registers():
            if used.access in WRITES:
                state.set(register(used.register), None)
        if instruction.op_count and instruction.op0_kind == OpKind.MEMORY and mnemonic not in {Mnemonic.CMP, Mnemonic.TEST}:
            raise RuntimeError("unverified memory write in hot path")
    return Edge()
