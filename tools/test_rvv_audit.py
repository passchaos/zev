"""RVV opcodes and CSRs must not be hidden by text or compressed disassembly."""
import os
import unittest
from isa_audit.disassembly import Function, Instruction, parse_disassembly
from isa_audit import riscv


def function(word, text):
    entry = Function(0x1000, {"entry"})
    entry.instructions = [Instruction(0x1000, word.to_bytes(4, "little"), text)]
    return {entry.address: entry}


class RvvAuditTests(unittest.TestCase):
    def test_word_form_disassembly_keeps_compressed_instructions(self):
        output = ("Disassembly of section .text:\n0000000000001000 <entry>:\n"
                  " 1000: 1141 addi sp, sp, -16\n"
                  " 1002: 0c02f7d7 vsetvli a5, t0, e8, m1, ta, ma\n"
                  " 1006: 8082 ret\n")
        table = "0000000000001000 g F .text 0000000000000008 entry\n"
        entry = parse_disassembly(output, table)[0x1000]
        self.assertEqual([len(i.raw) for i in entry.instructions], [2, 4, 2])
        self.assertEqual(entry.instructions[1].raw, bytes.fromhex("d7f7020c"))

    def test_missing_instructions_rejects_with_a_real_diagnostic(self):
        with self.assertRaisesRegex(RuntimeError, "no executable instructions decoded"):
            parse_disassembly("Disassembly of section .text:\n", "")

    def test_vector_csr_cannot_hide_behind_scalar_text(self):
        entries = function(0xc2202573, "ret")
        with self.assertRaisesRegex(RuntimeError, "encoded RVV CSR"):
            riscv.verify(entries, entries, ["zicsr"])

    def test_vector_opcodes_cannot_hide_behind_scalar_text(self):
        for word in [0x0c02f7d7, 0x02068407, 0x02068427]:
            entries = function(word, "ret")
            with self.assertRaisesRegex(RuntimeError, "encoded RVV instruction"):
                riscv.verify(entries, entries, ["zicsr"])

    def test_real_vsetvli_is_accepted_only_with_vector_permission(self):
        entries = function(0x0c02f7d7, "vsetvli a5, t0, e8, m1, ta, ma")
        zig = os.environ.get("ZEV_RVV_ZIG", "zig")
        self.assertEqual(riscv.verify(entries, entries, ["v"], zig), 1)
        with self.assertRaisesRegex(RuntimeError, "encoded RVV instruction"):
            riscv.verify(entries, entries, ["zicsr"], zig)

    def test_scalar_float_load_is_not_a_vector_load(self):
        entries = function(0x00053507, "fld fa0, 0(a0)")
        zig = os.environ.get("ZEV_RVV_ZIG", "zig")
        self.assertEqual(riscv.verify(entries, entries, ["f", "d"], zig), 1)


if __name__ == "__main__":
    unittest.main()
