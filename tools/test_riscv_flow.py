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

    def test_address_materialization_before_indirect_transfer(self):
        for instructions, target in [
            ([(0x01028313, 4, "addi t1, t0, 16"), (0x8302, 2, "jr t1")], 0x1010),
            ([(0x02c1, 2, "addi t0, t0, 16"), (0x00428067, 4, "jalr zero, 4(t0)")], 0x1014),
        ]:
            with self.subTest(target=target):
                functions = {0x1000: entry(0x1000, [(0x00000297, 4, "auipc t0, 0"), *instructions]),
                             target: entry(target, [(0x8082, 2, "ret")])}
                self.assertEqual(edges(functions, "riscv64")[0x1000], {target})

    def test_interior_target_uses_its_instruction_owner(self):
        functions = {0x1000: entry(0x1000, [(0x00a000ef, 4, "jal unrelated")]),
                     0x1008: entry(0x1008, [(0x0001, 2, "nop"), (0x8082, 2, "ret")])}
        self.assertEqual(closure(edges(functions, "riscv64"), {0x1000}), {0x1000, 0x1008})
        with self.assertRaisesRegex(RuntimeError, "interior of an ABI entry"):
            edges(functions, "riscv64", abi_entries={0x1008})

    def test_abi_interior_cannot_be_hidden_by_an_objdump_label(self):
        functions = {0x1000: entry(0x1000, [(0x00a000ef, 4, "jal unrelated")]),
                     0x1008: entry(0x1008, [(0x0001, 2, "nop")]),
                     0x100a: entry(0x100a, [(0x8082, 2, "ret")])}
        functions[0x1008].end = 0x100c
        with self.assertRaisesRegex(RuntimeError, "interior of an ABI entry"):
            edges(functions, "riscv64", abi_entries={0x1008})

    def test_jump_to_second_halfword_or_gap_is_rejected(self):
        for target, word in [(0x1004, 0x0040006f), (0x100a, 0x00a0006f)]:
            with self.subTest(target=target):
                functions = {0x1000: entry(0x1000, [(word, 4, "j unresolved")]),
                             0x1008: entry(0x1008, [(0x00008067, 4, "ret")])}
                with self.assertRaisesRegex(RuntimeError, "without a decoded instruction"):
                    edges(functions, "riscv64")

    def test_ebreak_does_not_become_an_indirect_branch(self):
        functions = {0x1000: entry(0x1000, [(0x00000017, 4, "auipc zero, 0"), (0x9002, 2, "ebreak")])}
        self.assertEqual(edges(functions, "riscv64")[0x1000], set())

    def test_materialization_survives_disassembler_label(self):
        functions = {0x1000: entry(0x1000, [(0x00000297, 4, "auipc t0, 0")]),
                     0x1004: entry(0x1004, [(0x01028313, 4, "addi t1, t0, 16"), (0x8302, 2, "jr t1")]),
                     0x1010: entry(0x1010, [(0x8082, 2, "ret")])}
        self.assertEqual(closure(edges(functions, "riscv64"), {0x1000}), set(functions))

    def test_fallthrough_cannot_enter_an_abi_entry(self):
        functions = {0x1000: entry(0x1000, [(0x0001, 2, "nop")]),
                     0x1002: entry(0x1002, [(0x8082, 2, "ret")])}
        self.assertEqual(closure(edges(functions, "riscv64"), {0x1000}), set(functions))
        with self.assertRaisesRegex(RuntimeError, "fallthrough.*enters an ABI entry"):
            edges(functions, "riscv64", abi_entries={0x1002})
        functions[0x1000] = entry(0x1000, [(0x8082, 2, "ret")])
        self.assertEqual(edges(functions, "riscv64", abi_entries={0x1002})[0x1000], set())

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
