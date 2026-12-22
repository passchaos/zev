from dataclasses import dataclass, field


def value(kind, numbers):
    numbers = frozenset(numbers)
    return (kind, numbers) if numbers and len(numbers) <= 16 else None


def constant(number):
    return value("constant", [number])


def merge(a, b):
    if a is None or b is None or a[0] != b[0]:
        return None
    return value(a[0], a[1] | b[1])


def add(a, b, scale=1, displacement=0):
    if a is None or b is None or b[0] != "constant" or a[0] == "entry":
        return None
    return value(a[0], [x + y * scale + displacement for x in a[1] for y in b[1]])


@dataclass
class State:
    registers: dict = field(default_factory=dict)
    memory: dict = field(default_factory=dict)

    def copy(self):
        return State(dict(self.registers), dict(self.memory))

    def set(self, register, data):
        if data is None:
            self.registers.pop(register, None)
        else:
            self.registers[register] = data

    def read(self, address, slots, width=8):
        if address is None:
            return None
        if address[0] == "plan" and width == 8 and address[1] <= slots:
            return value("entry", address[1])
        if address[0] == "stack":
            items = [self.memory[n][0] if n in self.memory and self.memory[n][1] == width else None for n in address[1]]
            result = items[0]
            for item in items[1:]:
                result = merge(result, item)
            return result
        return None

    def store(self, address, data, width=8):
        if address is None or address[0] != "stack":
            raise RuntimeError("hot path writes outside its stack frame")
        for number in address[1]:
            for previous, (_, size) in list(self.memory.items()):
                if previous < number + width and number < previous + size:
                    self.memory.pop(previous)
            if data is None or len(address[1]) != 1:
                self.memory.pop(number, None)
            else:
                self.memory[number] = (data, width)


@dataclass
class Edge:
    kind: str = "next"
    target: int | None = None
    entry: object = None


def verify(functions, root, architecture, slots, expected, ancestors=()):
    if root in ancestors:
        raise RuntimeError("recursive hot-path helper")
    function = functions[root]
    instructions = {i.address: i for i in function.instructions}
    if not instructions or function.data_ranges:
        raise RuntimeError("hot path has no verified code or contains a jump table")
    if architecture == "x86_64":
        from .x86 import step
        initial = State({"rsp": value("stack", [0]), "rdi": value("plan", [0])})
    else:
        from .arm import step
        initial = State({"sp": value("stack", [0]), "x0": value("plan", [0])})
    pending = [(function.address, initial, 0, frozenset())]
    exits, visited, comparisons = [], set(), set()
    while pending:
        address, state, calls, path = pending.pop()
        if address in path:
            raise RuntimeError("hot path contains a loop or control-flow cycle")
        path = path | {address}
        if address not in instructions:
            raise RuntimeError("unverified hot-path control-flow target")
        line = instructions[address]
        visited.add(address)
        edge = step(line, state, slots)
        following = address + len(line.raw)
        if edge.kind in {"indirect_call", "indirect_tail"}:
            if edge.entry is None or edge.entry[0] != "entry" or not edge.entry[1] <= slots:
                raise RuntimeError("indirect target is not loaded from verified Plan entry slots")
            calls += 1
            if calls > expected:
                raise RuntimeError("hot path calls more than one entry")
            if edge.kind == "indirect_tail":
                exits.append(calls)
            else:
                pending.append((following, state, calls, path))
        elif edge.kind == "return":
            exits.append(calls)
        elif edge.kind in {"branch", "conditional", "call"}:
            target = edge.target
            if target in instructions:
                pending.append((target, state.copy(), calls, path))
                if edge.kind == "conditional":
                    comparisons.add(address)
                    pending.append((following, state, calls, path))
                elif edge.kind == "call":
                    raise RuntimeError("hot path calls an internal code label")
            elif target in functions and expected == 0 and edge.kind in {"branch", "call"}:
                verify(functions, target, architecture, frozenset(), 0, (*ancestors, root))
                if edge.kind == "call":
                    pending.append((following, state, calls, path))
                else:
                    exits.append(calls)
            else:
                raise RuntimeError("hot dispatcher reaches a direct helper or unknown function")
        elif edge.kind == "next":
            pending.append((following, state, calls, path))
        else:
            raise RuntimeError("unsupported hot-path control flow")
    if not exits or any(count != expected for count in exits):
        raise RuntimeError("hot path does not call its entry exactly once")
    return {"functions": sorted(function.names), "instructions": len(visited), "paths": len(exits),
            "indirect_calls_per_path": expected, "conditional_branches": len(comparisons),
            "entry_slots": sorted(slots), "assembly": [instructions[a].text for a in sorted(visited)]}
