"""Recognize checked absolute x86 jump-table tails inside sized ELF functions."""
import re


def mnemonic(line):
    words = line.text.split()
    while words and words[0] in {"rep", "repne", "data16", "rex64", "lock"}:
        words.pop(0)
    return words[0] if words else ""


def target(line):
    match = re.search(r"(?:0x)?([0-9a-fA-F]+)\s+<", line.text)
    return int(match[1], 16) if match else None


def relocated_branches(functions, table):
    """Resolve rel32 ELF edges and prove direct calls to local UD2 stubs."""
    from iced_x86 import FlowControl
    from .x86 import decode

    sections = {function.section for function in functions.values()}
    definitions = {}
    for line in table.splitlines():
        match = re.match(r"^([0-9a-fA-F]+)\s+(.*?)\s+[0-9a-fA-F]{8,16}\s+(.+)$", line)
        if match is None:
            continue
        symbol = match[3].removeprefix(".hidden ")
        section = match[2].split()[-1]
        local = re.fullmatch(r"l\s+F\s+(\S+)", match[2]) is not None
        definitions.setdefault(symbol, []).append((section, int(match[1], 16), local))
    references = {line.branch_relocation for f in functions.values() for line in f.instructions if line.branch_relocation}
    destinations = {}
    result = set()
    for expression in references:
        split = re.fullmatch(r"(.+?)([+-]0x[0-9a-fA-F]+)", expression)
        if split and expression in definitions:
            continue  # The disassembler cannot disambiguate these spellings.
        symbol, addend = (split[1], int(split[2], 16)) if split else (expression, 0)
        candidates = definitions.get(symbol, [(symbol, 0, False)] if symbol in sections else [])
        if len(candidates) != 1:
            continue
        section, address, local = candidates[0]
        if section not in sections:
            continue
        destinations[expression] = (section, address + addend + 4)
        # A rel32 addend of -4 selects the beginning of the callee.
        function = functions.get((section, address)) if local and addend == -4 else None
        if function is None or function.end is None:
            continue
        instructions = [line for line in function.instructions if line.address < function.end]
        if not instructions or instructions[-1].raw != b"\x0f\x0b":
            continue
        position = function.address
        try:
            for line in instructions[:-1]:
                if line.address != position or decode(line).flow_control not in (
                        FlowControl.NEXT, FlowControl.CALL, FlowControl.INDIRECT_CALL):
                    break
                position += len(line.raw)
            else:
                if position == instructions[-1].address and position + 2 == function.end:
                    result.add(expression)
        except RuntimeError:
            continue
    return destinations, result


def returning_functions(functions, plans):
    """Least fixed point: a function returns only if a machine path reaches RET.

    Unknown indirect calls/escapes are conservative. Direct call cycles without
    a returning path do not falsely make panic/exit handlers fall through.
    """
    returning = set()
    callers = {address: set() for address in functions}
    for function in functions.values():
        for line in function.instructions:
            callee = target(line)
            if callee in callers and (mnemonic(line).startswith("call") or mnemonic(line).startswith("j")):
                callers[callee].add(function.address)
    pending = set(functions)
    while pending:
        entry = pending.pop()
        function = functions[entry]
        end, by_address, tables = plans.get(entry, (
            function.end or max(line.address + len(line.raw) for line in function.instructions),
            {line.address: line for line in function.instructions}, {},
        ))
        work = [entry]
        seen = set()
        may_return = False
        while work and not may_return:
            address = work.pop()
            if address in seen:
                continue
            seen.add(address)
            line = by_address.get(address)
            if line is None or address >= end:
                may_return = True
                continue
            operation, callee = mnemonic(line), target(line)
            if operation.startswith("ret"):
                may_return = True
            elif operation in {"ud2", "int3", "hlt"}:
                continue
            elif address in tables:
                work.extend(tables[address])
            elif operation.startswith("call"):
                if callee not in functions or callee in returning:
                    work.append(address + len(line.raw))
            elif operation in {"jmp", "jmpq"}:
                if callee is None:
                    may_return = True
                elif function.address <= callee < end:
                    work.append(callee)
                elif callee not in functions or callee in returning:
                    may_return = True
            else:
                if (operation.startswith("j") or operation.startswith("loop")) and callee is not None:
                    work.append(callee)
                work.append(address + len(line.raw))
        if may_return and entry not in returning:
            returning.add(entry)
            pending.update(callers[entry] - returning)
    return returning


def remove_tables(functions, images):
    plans = {}
    ordered = sorted(functions.values(), key=lambda f: f.address)
    next_address = {function.address: ordered[i + 1].address for i, function in enumerate(ordered[:-1])
                    if function.section == ordered[i + 1].section}
    for function in functions.values():
        if function.end is None or function.section not in images:
            continue
        original_end = function.end
        references = {}
        for line in function.instructions:
            match = re.match(r"jmpq?\s+\*0x([0-9a-fA-F]+)\(\s*,\s*%[a-z0-9]+\s*,\s*8\)", line.text)
            if match:
                address = int(match[1], 16)
                if function.address <= address < original_end:
                    references[line.address] = address
        if not references:
            continue
        data_start = min(references.values())
        base, raw = images[function.section]
        if data_start < base or original_end > base + len(raw) or (original_end - data_start) % 8:
            raise RuntimeError("unverified inline jump-table extent")
        by_address = {line.address: line for line in function.instructions if line.address < data_start}
        tables = {}
        for branch, address in references.items():
            values = [int.from_bytes(raw[i - base:i - base + 8], "little") for i in range(address, original_end, 8)]
            if not values or any(value not in by_address or not function.address <= value < data_start for value in values):
                raise RuntimeError("inline jump table targets non-code bytes")
            tables[branch] = values
        plans[function.address] = (data_start, by_address, tables)
    returning = returning_functions(functions, plans)
    for function in functions.values():
        function.nonreturning = function.address not in returning
    for entry, (data_start, by_address, tables) in plans.items():
        function = functions[entry]
        original_end = function.end
        # Traverse every table target as well as direct branches. Only classify
        # the bytes as data when no reachable path can fall through into them.
        pending = [function.address]
        seen = set()
        while pending:
            address = pending.pop()
            if address in seen:
                continue
            seen.add(address)
            if data_start <= address < original_end:
                raise RuntimeError(f"reachable control flow enters inline jump table: {sorted(function.names)} at {address:x} table {data_start:x}")
            if not function.address <= address < data_start:
                continue
            line = by_address.get(address)
            if line is None or address + len(line.raw) > data_start:
                raise RuntimeError("inline jump-table control flow lacks an instruction boundary")
            operation = mnemonic(line)
            if operation.startswith("ret") or operation in {"ud2", "int3", "hlt"}:
                continue
            if address in tables:
                pending.extend(tables[address])
                continue
            callee = target(line)
            if operation.startswith("call") and callee in functions and callee not in returning:
                continue
            if operation in {"jmp", "jmpq"}:
                if callee is not None:
                    pending.append(callee)
                continue
            if operation.startswith("j") or operation.startswith("loop"):
                if callee is not None:
                    pending.append(callee)
            pending.append(address + len(line.raw))
        # Linear disassembly can straddle the table boundary in unreachable
        # alignment bytes. Reachable straddles were rejected above.
        straddles = [line.address for line in by_address.values() if line.address + len(line.raw) > data_start]
        code_end = min(straddles, default=data_start)
        excluded_end = max(original_end, max(line.address + len(line.raw) for line in function.instructions))
        excluded_end = next_address.get(function.address, excluded_end)
        function.instructions = [line for line in function.instructions if line.address < code_end]
        function.end = code_end
        function.data_ranges.append((code_end, excluded_end))
