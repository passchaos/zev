"""ELF extent checks must exclude linker bytes without hiding reachable code."""
import unittest
from isa_audit.disassembly import parse_disassembly
from isa_audit import x86


def outputs(body, size, gap="       1002: 60 <unknown>\n", relocation=""):
    disassembly = "Disassembly of section .text:\n0000000000001000 <entry>:\n" + body + relocation + gap + "0000000000001010 <other>:\n       1010: c3 retq\n"
    table = f"0000000000001000 g F .text {size:016x} entry\n0000000000001010 g F .text 0000000000000001 other\n"
    return disassembly, table


class DisassemblyBoundsTests(unittest.TestCase):
    def inline_table(self, pointer=0x1007, return_instruction="       1007: c3 retq\n", other="       1020: c3 retq\n", other_size=1):
        jump = bytes.fromhex("ff24c510100000")
        code = jump + b"\xc3" + b"\0" * 8
        raw = code + pointer.to_bytes(8, "little") + b"\0" * 8 + b"\xc3"
        output = ("Disassembly of section .text:\n0000000000001000 <entry>:\n"
                  "       1000: ff 24 c5 10 10 00 00 jmpq *0x1010(,%rax,8)\n" + return_instruction +
                  "       1008: 00 00 addb %al,(%rax)\n       100a: 00 00 addb %al,(%rax)\n"
                  "       100c: 00 00 addb %al,(%rax)\n       100e: 00 00 addb %al,(%rax)\n"
                  "       1010: 07 <unknown>\n       1018: 00 00 addb %al,(%rax)\n"
                  "0000000000001020 <other>:\n" + other)
        table = f"0000000000001000 g F .text 0000000000000018 entry\n0000000000001020 g F .text {other_size:016x} other\n"
        return output, table, {".text": (0x1000, raw)}

    def test_inline_table_is_data_only_after_code_targets_are_verified(self):
        output, table, images = self.inline_table()
        functions = parse_disassembly(output, table, images=images)
        self.assertEqual(functions[0x1000].data_ranges, [(0x1010, 0x1020)])
        x86.verify(functions, functions, [])

    def test_inline_table_cannot_target_its_own_data(self):
        output, table, images = self.inline_table(pointer=0x1010)
        with self.assertRaisesRegex(RuntimeError, "non-code bytes"):
            parse_disassembly(output, table, images=images)

    def test_inline_table_fallthrough_is_rejected(self):
        output, table, images = self.inline_table(return_instruction="       1007: 90 nop\n")
        with self.assertRaisesRegex(RuntimeError, "inline jump table"):
            parse_disassembly(output, table, images=images)

    def test_machine_proven_nonreturning_call_keeps_table_unreachable(self):
        output, table, images = self.inline_table(return_instruction="       1007: e8 14 00 00 00 callq 0x1020 <other>\n",
                                                other="       1020: eb fe jmp 0x1020 <other>\n", other_size=2)
        functions = parse_disassembly(output, table, images=images)
        self.assertTrue(functions[0x1000].nonreturning)
        self.assertTrue(functions[0x1020].nonreturning)
        # Replacing the loop with a real return must make the table path fail.
        output = output.replace("       1020: eb fe jmp 0x1020 <other>", "       1020: c3 retq")
        with self.assertRaisesRegex(RuntimeError, "inline jump table"):
            parse_disassembly(output, table, images=images)

    def test_return_followed_by_linker_bytes_uses_exact_symbol_extent(self):
        functions = parse_disassembly(*outputs("       1000: c3 retq\n", 1))
        self.assertEqual(len(functions[0x1000].instructions), 1)
        x86.verify(functions, functions, [])

    def test_self_hosted_lazy_code_object_symbol_has_a_checked_extent(self):
        output, table = outputs("       1000: c3 retq\n", 1)
        output = output.replace("<entry>", "<__lazy_code_entry>")
        table = table.replace("g F .text 0000000000000001 entry", "l O .text 0000000000000001 __lazy_code_entry")
        functions = parse_disassembly(output, table)
        self.assertEqual(functions[0x1000].end, 0x1001)
        x86.verify(functions, functions, [])

    def test_ordinary_object_symbols_do_not_hide_executable_bytes(self):
        output, table = outputs("       1000: c3 retq\n", 1)
        table = table.replace("g F .text 0000000000000001 entry", "l O .text 0000000000000001 data")
        functions = parse_disassembly(output, table)
        with self.assertRaisesRegex(RuntimeError, "unverified x86 encoding"):
            x86.verify(functions, functions, [])

    def test_unknown_encoding_inside_function_stays_rejected(self):
        functions = parse_disassembly(*outputs("       1000: 60 <unknown>\n       1001: c3 retq\n", 2))
        with self.assertRaisesRegex(RuntimeError, "unverified x86 encoding"):
            x86.verify(functions, functions, [])

    def test_fallthrough_does_not_hide_bytes_outside_declared_extent(self):
        functions = parse_disassembly(*outputs("       1000: 90 nop\n", 1))
        with self.assertRaisesRegex(RuntimeError, "unverified x86 encoding"):
            x86.verify(functions, functions, [])

    def test_direct_jump_into_linker_gap_is_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "non-function bytes"):
            parse_disassembly(*outputs("       1000: eb 02 jmp 0x1004 <entry+0x4>\n", 2))

    def test_relocated_object_jump_is_checked_after_link(self):
        arguments = outputs("       1000: e9 00 00 00 00 jmp 0x1005 <entry+0x5>\n", 5,
                            gap="       1005: 60 <unknown>\n", relocation="       1001: R_X86_64_PLT32 other-0x4\n")
        functions = parse_disassembly(*arguments, relocatable=True)
        self.assertTrue(functions[".text", 0x1000].instructions[0].relocated)
        x86.verify(functions, functions, [])
        with self.assertRaisesRegex(RuntimeError, "non-function bytes"):
            parse_disassembly(*arguments)

    def test_relocated_call_to_local_trap_bounds_noncode_tail(self):
        disassembly = ("Disassembly of section .text:\n"
                       "0000000000001000 <caller>:\n"
                       "   1000: e8 00 00 00 00 callq 0x1005 <caller+0x5>\n"
                       "   1001: R_X86_64_PLT32 stub-0x4\n"
                       "   1005: 60 <unknown>\n"
                       "0000000000001010 <stub>:\n"
                       "   1010: e8 00 00 00 00 callq 0x1015 <stub+0x5>\n"
                       "   1011: R_X86_64_PLT32 forward-0x4\n"
                       "   1015: 0f 0b ud2\n")
        symbols = ("0000000000001000 g F .text 0000000000000005 caller\n"
                   "0000000000001010 l F .text 0000000000000007 stub\n")
        result = parse_disassembly(disassembly, symbols, relocatable=True)
        self.assertEqual(result[".text", 0x1000].end, 0x1005)
        self.assertEqual(len(result[".text", 0x1000].instructions), 1)
        x86.verify(result, result, [])
        incoming = (disassembly + "0000000000001020 <incoming>:\n"
                    "   1020: e9 00 00 00 00 jmp 0x1025 <incoming+0x5>\n"
                    "   1021: R_X86_64_PC32 caller+0x1\n")
        with self.assertRaisesRegex(RuntimeError, "non-function bytes.*target 1005"):
            parse_disassembly(incoming, symbols, relocatable=True)
        for code, table in (
            (disassembly, symbols.replace("l F", "g F")),
            (disassembly, symbols + "0000000000000000 g F *UND* 0000000000000000 stub\n"),
            (disassembly.replace("e8 00 00 00 00 callq 0x1015", "e9 00 00 00 00 jmp 0x1015"), symbols),
            (disassembly.replace("stub-0x4", "stub-0x2"), symbols),
        ):
            with self.subTest(code=code, table=table):
                rejected = parse_disassembly(code, table, relocatable=True)
                with self.assertRaisesRegex(RuntimeError, "unverified x86 encoding"):
                    x86.verify(rejected, rejected, [])

    def test_relocatable_sections_keep_distinct_function_coordinates(self):
        output = "Disassembly of section .text:\n0000000000000000 <entry>:\n       0: c3 retq\nDisassembly of section .text.unlikely:\n0000000000000000 <cold>:\n       0: c3 retq\n"
        table = "0000000000000000 g F .text 0000000000000001 entry\n0000000000000000 l F .text.unlikely 0000000000000001 cold\n"
        functions = parse_disassembly(output, table, relocatable=True)
        self.assertEqual(set(functions), {(".text", 0), (".text.unlikely", 0)})
        x86.verify(functions, functions, [])

    def test_undefined_symbols_cannot_create_function_aliases(self):
        output, table = outputs("       1000: c3 retq\n", 1)
        table += "0000000000001000 g F *UND* 0000000000000000 fake_abi\n"
        functions = parse_disassembly(output, table)
        self.assertNotIn("fake_abi", functions[0x1000].names)

    def test_symbol_cannot_split_an_instruction(self):
        with self.assertRaisesRegex(RuntimeError, "splits an instruction"):
            parse_disassembly(*outputs("       1000: eb 02 jmp 0x1010 <other>\n", 1))

    def test_conflicting_alias_extent_is_rejected(self):
        output, table = outputs("       1000: c3 retq\n", 1)
        table += "0000000000001000 l F .text 0000000000000002 alias\n"
        with self.assertRaisesRegex(RuntimeError, "inconsistent ELF function extent"):
            parse_disassembly(output, table)


if __name__ == "__main__":
    unittest.main()
