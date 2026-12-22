import unittest
from isa_audit.disassembly import Function, Instruction, edges, closure, normalized


def entry(address, words):
    result = Function(address)
    for word, width, text in words:
        result.instructions.append(Instruction(address, word.to_bytes(width, "little"), text))
        address += width
    return result


class RiscvFlowTests(unittest.TestCase):
    def test_direct_jal_uses_encoded_target(self):
        functions = {0x1000: entry(0x1000, [(0x008000ef, 4, "jal unrelated")]), 0x1008: entry(0x1008, [(0x8082, 2, "ret")])}
        self.assertEqual(edges(functions, "riscv64")[0x1000], {0x1008})

    def test_long_pc_relative_call_and_return(self):
        functions = {0x1000: entry(0x1000, [(0x00000097, 4, "auipc ra, 0"), (0x010080e7, 4, "jalr ra, 16(ra)")]),
                     0x1010: entry(0x1010, [(0x8082, 2, "ret")])}
        graph = edges(functions, "riscv64")
        self.assertEqual(closure(graph, {0x1000}), {0x1000, 0x1010})
        self.assertEqual(graph[0x1010], set())

    def test_compressed_jump_and_pc_relative_jalr(self):
        functions = {0x1000: entry(0x1000, [(0xa021, 2, "j unrelated")]),
                     0x1008: entry(0x1008, [(0x00000097, 4, "auipc ra, 0"), (0x9082, 2, "jalr ra")])}
        self.assertEqual(edges(functions, "riscv64")[0x1000], {0x1008})

    def test_conditional_branch_and_boundaries(self):
        functions = {0x1000: entry(0x1000, [(0x00000463, 4, "beq zero, zero, unrelated")]),
                     0x1008: entry(0x1008, [(0x8082, 2, "ret")])}
        graph = edges(functions, "riscv64")
        self.assertEqual(graph[0x1000], {0x1008})
        self.assertEqual(closure(graph, {0x1000}, {0x1008}), {0x1000})

    def test_unrelated_base_register_does_not_invent_a_call(self):
        functions = {0x1000: entry(0x1000, [(0x00000517, 4, "auipc a0, 0"), (0x010080e7, 4, "jalr ra, 16(ra)")]),
                     0x1010: entry(0x1010, [(0x8082, 2, "ret")])}
        self.assertEqual(edges(functions, "riscv64")[0x1000], set())

    def test_low_address_fixups_preserve_addi_and_jalr_register_shapes(self):
        source = entry(0, [(0x00058593, 4, "mv a1, a1"), (0x000080e7, 4, "jalr ra")])
        linked = entry(0x1000, [(0xf4058593, 4, "addi a1, a1, -0xc0"), (0x602080e7, 4, "jalr 0x602(ra)")])
        self.assertEqual(normalized(source, "riscv64"), normalized(linked, "riscv64"))
        other_register = entry(0x1000, [(0xf4058513, 4, "addi a0, a1, -0xc0"), (0x602080e7, 4, "jalr 0x602(ra)")])
        self.assertNotEqual(normalized(source, "riscv64"), normalized(other_register, "riscv64"))
        other_opcode = entry(0x1000, [(0xf405e593, 4, "ori a1, a1, -0xc0"), (0x602080e7, 4, "jalr 0x602(ra)")])
        self.assertNotEqual(normalized(source, "riscv64"), normalized(other_opcode, "riscv64"))


if __name__ == "__main__":
    unittest.main()
