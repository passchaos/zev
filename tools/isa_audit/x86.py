"""Use exact opcode CPUID metadata, including AVX-512 subsets and BMI."""
import iced_x86 as iced

NAMES = {value: name for name, value in vars(iced.CpuidFeature).items() if name.isupper()}
BASE = {"INTEL8086", "INTEL186", "INTEL286", "INTEL386", "INTEL486", "X64", "CPUID", "SYSCALL", "PAUSE", "TSC"}
ALIASES = {"BMI1": "bmi", "CMPXCHG16B": "cx16", "FPU": "x87", "FPU287": "x87", "FPU387": "x87",
           "MULTIBYTENOP": "nopl", "PCLMULQDQ": "pclmul", "RDRAND": "rdrnd", "PREFETCHW": "prfchw",
           "CET_IBT": "ibt", "CET_SS": "shstk", "CLFSH": "clflush", "D3NOW": "3dnow", "D3NOWEXT": "3dnowa"}
MASK = 0x1C000000


def decode(instruction):
    result = iced.Decoder(64, instruction.raw, ip=instruction.address).decode()
    if result.code == iced.Code.INVALID or result.len != len(instruction.raw):
        raise RuntimeError(f"unverified x86 encoding at {instruction.address:x}: {instruction.text}")
    return result


def requirements(instruction):
    result = set()
    for feature in decode(instruction).cpuid_features():
        name = NAMES[feature]
        if name in BASE:
            continue
        result.add(ALIASES.get(name, name.lower().replace("avx512_", "avx512")))
        if name.startswith("AVX512"):
            result.add("avx512f")
    return result


def verify(functions, addresses, features, allow_xgetbv=False):
    missing = []
    count = 0
    for address in addresses:
        function = functions[address]
        for instruction in function.instructions:
            required = requirements(instruction)
            if decode(instruction).mnemonic == iced.Mnemonic.XGETBV and allow_xgetbv and any(n.endswith("readXcr0") for n in function.names):
                required.discard("xsave")
            absent = required - set(features)
            if absent:
                missing.append({"function": sorted(function.names), "address": hex(instruction.address), "instruction": instruction.text, "missing": sorted(absent)})
            count += 1
    if missing:
        raise RuntimeError(f"undeclared x86 ISA requirements: {missing[:12]}")
    return count


def reg(register):
    return iced.RegisterExt.full_register(register)


def operand(instruction, index, registers, memory):
    kind = instruction.op_kind(index)
    if kind == iced.OpKind.REGISTER:
        return registers.get(reg(instruction.op_register(index)))
    if kind == iced.OpKind.MEMORY:
        if instruction.memory_index != iced.Register.NONE:
            return None
        return memory.get((reg(instruction.memory_base), instruction.memory_displacement64))
    if kind in {iced.OpKind.IMMEDIATE8, iced.OpKind.IMMEDIATE16, iced.OpKind.IMMEDIATE32, iced.OpKind.IMMEDIATE64,
                iced.OpKind.IMMEDIATE8TO16, iced.OpKind.IMMEDIATE8TO32, iced.OpKind.IMMEDIATE8TO64, iced.OpKind.IMMEDIATE32TO64}:
        return ("constant", instruction.immediate(index) & 0xFFFFFFFF)
    return None


def store(instruction, value, registers, memory):
    if instruction.op0_kind == iced.OpKind.REGISTER:
        key = reg(instruction.op0_register)
        if value is None: registers.pop(key, None)
        else: registers[key] = value
    elif instruction.op0_kind == iced.OpKind.MEMORY and instruction.memory_index == iced.Register.NONE:
        key = (reg(instruction.memory_base), instruction.memory_displacement64)
        if value is None: memory.pop(key, None)
        else: memory[key] = value


def verify_guard(functions):
    raw = {address for address, f in functions.items() if any(n.endswith("readXcr0") for n in f.names)}
    wrappers = {address for address, f in functions.items() if any(n.endswith("readXcr0IfEnabled") for n in f.names)}
    xgetbv = [instruction for f in functions.values() for instruction in f.instructions if decode(instruction).mnemonic == iced.Mnemonic.XGETBV]
    if not xgetbv:
        return {"xgetbv": 0, "guarded_edges": 0}
    if not raw or not wrappers:
        raise RuntimeError("XGETBV lacks the isolated, guarded probe functions")
    for address, f in functions.items():
        for line in f.instructions:
            instruction = decode(line)
            if instruction.mnemonic == iced.Mnemonic.XGETBV and address not in raw:
                raise RuntimeError("XGETBV is outside its isolated probe function")
            if instruction.flow_control in {iced.FlowControl.CALL, iced.FlowControl.UNCONDITIONAL_BRANCH} and instruction.near_branch_target in raw and address not in wrappers:
                raise RuntimeError("unguarded direct edge to XGETBV probe")
    checked = 0
    for address in wrappers:
        instructions = {x.address: decode(x) for x in functions[address].instructions}
        pending = [(min(instructions), {}, {}, None, 0)]
        seen = set()
        while pending:
            ip, registers, memory, compare, ones = pending.pop()
            signature = (ip, tuple(sorted(registers.items())), tuple(sorted(memory.items())), compare, ones)
            if signature in seen: continue
            seen.add(signature)
            if len(seen) > 10000: raise RuntimeError("unverified XGETBV guard control flow")
            instruction = instructions.get(ip)
            if instruction is None: continue
            mnemonic = instruction.mnemonic
            if mnemonic == iced.Mnemonic.CPUID:
                leaf = registers.get(iced.Register.RAX)
                registers = {k: v for k, v in registers.items() if k not in {iced.Register.RAX, iced.Register.RBX, iced.Register.RCX, iced.Register.RDX}}
                if leaf == ("constant", 1): registers[iced.Register.RCX] = ("flags", 0xFFFFFFFF)
                compare = None
            elif mnemonic in {iced.Mnemonic.MOV, iced.Mnemonic.MOVZX}:
                store(instruction, operand(instruction, 1, registers, memory), registers, memory)
            elif mnemonic == iced.Mnemonic.XOR and instruction.op0_kind == instruction.op1_kind == iced.OpKind.REGISTER and instruction.op0_register == instruction.op1_register:
                store(instruction, ("constant", 0), registers, memory); compare = None
            elif mnemonic == iced.Mnemonic.AND:
                value = operand(instruction, 0, registers, memory)
                mask = operand(instruction, 1, registers, memory)
                new = (value[0], value[1] & mask[1]) if value and mask and mask[0] == "constant" else None
                store(instruction, new, registers, memory); compare = None
            elif mnemonic == iced.Mnemonic.NOT:
                value = operand(instruction, 0, registers, memory)
                new = None
                if value and value[0] == "flags": new = ("not_flags", value[1])
                elif value and value[0] == "not_flags": new = ("flags", value[1])
                elif value and value[0] == "constant": new = ("constant", ~value[1] & 0xFFFFFFFF)
                store(instruction, new, registers, memory)
            elif mnemonic == iced.Mnemonic.CMP:
                value = operand(instruction, 0, registers, memory); constant = operand(instruction, 1, registers, memory)
                compare = None
                if value and value[0] in {"flags", "not_flags"} and constant and constant[0] == "constant":
                    compare = (value[1], constant[1] if value[0] == "flags" else ~constant[1] & value[1])
            elif mnemonic == iced.Mnemonic.TEST:
                value = operand(instruction, 0, registers, memory); mask = operand(instruction, 1, registers, memory)
                compare = None
                if value and value[0] in {"flags", "not_flags"} and mask and mask[0] == "constant":
                    tested = value[1] & mask[1]
                    compare = (tested, tested if value[0] == "not_flags" else 0)
            elif instruction.flow_control == iced.FlowControl.CONDITIONAL_BRANCH:
                true_ones = false_ones = ones
                if compare and mnemonic in {iced.Mnemonic.JE, iced.Mnemonic.JNE}:
                    equal_ones = ones | (compare[0] & compare[1])
                    if mnemonic == iced.Mnemonic.JE: true_ones = equal_ones
                    else: false_ones = equal_ones
                pending.append((instruction.near_branch_target, registers.copy(), memory.copy(), None, true_ones))
                pending.append((instruction.next_ip, registers.copy(), memory.copy(), None, false_ones))
                continue
            elif instruction.flow_control in {iced.FlowControl.CALL, iced.FlowControl.UNCONDITIONAL_BRANCH}:
                if instruction.near_branch_target in raw:
                    if ones & MASK != MASK: raise RuntimeError("XGETBV edge lacks XSAVE/OSXSAVE/AVX proof")
                    checked += 1; continue
                if instruction.flow_control == iced.FlowControl.UNCONDITIONAL_BRANCH:
                    pending.append((instruction.near_branch_target, registers, memory, compare, ones)); continue
                registers.clear(); compare = None
            elif instruction.flow_control == iced.FlowControl.RETURN:
                continue
            elif mnemonic not in {iced.Mnemonic.PUSH, iced.Mnemonic.POP, iced.Mnemonic.NOP, iced.Mnemonic.LEA}:
                # Unknown value-producing instructions cannot establish a CPU proof.
                if instruction.op_count: store(instruction, None, registers, memory)
                compare = None
            pending.append((instruction.next_ip, registers, memory, compare, ones))
    if checked == 0: raise RuntimeError("no verified control-flow edge to XGETBV")
    return {"xgetbv": len(xgetbv), "guarded_edges": checked}
