"""Reject hidden calls, loops, atomics and indirect targets outside Plan entries."""
import unittest
from iced_x86 import Decoder

from hotpath.flow import verify
from isa_audit.disassembly import Function, Instruction


def x86(code, address=0x1000):
    return Function(address, {"fixture"}, [Instruction(i.ip, bytes.fromhex(code)[i.ip - address:i.next_ip - address], str(i)) for i in Decoder(64, bytes.fromhex(code), ip=address)])


def arm(words, address=0x1000):
    from hotpath.arm import DECODER
    raw = b"".join(word.to_bytes(4, "little") for word in words)
    return Function(address, {"fixture"}, [Instruction(i.address, i.bytes, i.mnemonic + " " + i.op_str) for i in DECODER.disasm(raw, address)])


class HotpathTests(unittest.TestCase):
    def check(self, function, arch="x86_64", slots=frozenset([88]), expected=1, other=()):
        return verify({f.address: f for f in (function, *other)}, function.address, arch, slots, expected)

    def test_single_pointer_load_and_tail_call(self):
        report = self.check(x86("488b4758ffe0"))
        self.assertEqual(1, report["indirect_calls_per_path"])
        self.assertEqual(1, report["paths"])

    def test_condition_selected_index_stays_in_known_entry_slots(self):
        code = "31c0483b97800000000f93c0488d04c558000000488b0407ffe0"
        self.check(x86(code), slots=frozenset([88, 96]))
        with self.assertRaisesRegex(RuntimeError, "not loaded"):
            self.check(x86(code), slots=frozenset([88]))

    def test_non_entry_plan_field_is_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "not loaded"):
            self.check(x86("488b8780000000ffe0"))

    def test_constant_code_pointer_is_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "not loaded"):
            self.check(x86("48b80010000000000000ffe0"))

    def test_second_entry_call_is_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "more than one"):
            self.check(x86("4889fbff5358ff5358c3"))

    def test_hidden_direct_helper_is_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "direct helper"):
            self.check(x86("e80b000000488b4758ffe0"), other=[x86("c3", 0x1010)])

    def test_loops_and_probe_instructions_are_rejected(self):
        for code, message in [("ebfe", "loop"), ("0fa2c3", "probe"), ("f048830701c3", "atomic")]:
            with self.assertRaisesRegex(RuntimeError, message):
                self.check(x86(code))

    def test_direct_pure_helper_has_no_indirection(self):
        self.check(x86("e90b000000"), slots=frozenset(), expected=0, other=[x86("c3", 0x1010)])

    def test_backward_edge_without_cycle_remains_valid(self):
        # First jump skips a return; the second jumps back to that return once.
        self.check(x86("eb01c3ebfd"), slots=frozenset(), expected=0)

    def test_arm_pointer_load_and_wrong_field(self):
        self.check(arm([0xf9402c02, 0xd61f0040]), arch="aarch64")
        with self.assertRaisesRegex(RuntimeError, "not loaded"):
            self.check(arm([0xf9404002, 0xd61f0040]), arch="aarch64")

    def test_arm_loop_probe_and_plan_write_are_rejected(self):
        for words, message in [([0x14000000], "loop"), ([0xd53bd040, 0xd65f03c0], "probe"), ([0xf9000002, 0xd65f03c0], "outside")]:
            with self.assertRaisesRegex(RuntimeError, message):
                self.check(arm(words), arch="aarch64")


if __name__ == "__main__":
    unittest.main()
