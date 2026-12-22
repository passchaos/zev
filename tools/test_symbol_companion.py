"""Verify that stripped audit cannot borrow symbols from a changed program."""
from pathlib import Path
import struct
import tempfile
import unittest
from isa_audit.sections import exports, sections, verify_companion


def elf(code=b"\xc3", data=b"abc", address=0x1000, entry=0x1000, debug=b"debug", padding=b"\0",
        tls_offset=None, tls_size=0, tls_memory=16, attributes=None):
    names = b"\0.text\0.rodata\0.bss\0.shstrtab\0.debug_info\0.riscv.attributes\0"
    phcount = 1 + (tls_offset is not None) + (attributes is not None)
    result = bytearray(max(128, 64 + 56 * phcount))
    result[:6] = b"\x7fELF\x02\x01"
    struct.pack_into("<H", result, 18, 62 if attributes is None else 243)
    struct.pack_into("<Q", result, 24, entry)
    struct.pack_into("<Q", result, 32, 64)
    struct.pack_into("<HH", result, 54, 56, phcount)
    if tls_offset is not None:
        struct.pack_into("<IIQQQQQQ", result, 120, 7, 4, tls_offset, 0x4000, 0x4000, tls_size, tls_memory, 8)
    records = [(0,) * 10]
    for label, kind, flags, addr, content, size in [
        (".text", 1, 6, address, code, len(code)),
        (".rodata", 1, 2, 0x2000, data, len(data)),
        (".bss", 8, 3, 0x3000, b"", 16),
        (".shstrtab", 3, 0, 0, names, len(names)),
        (".debug_info", 1, 0, 0, debug, len(debug)),
    ]:
        if label == ".shstrtab":
            result.extend(padding)
            load_size = len(result)
        records.append((names.index(label.encode()), kind, flags, addr, len(result), size, 0, 0, 1, 0))
        result.extend(content)
    if attributes is not None:
        kind, pos, size = 0x70000003, len(result), len(attributes)
        struct.pack_into("<IIQQQQQQ", result, 64 + (phcount - 1) * 56, kind, 4, pos, 0, 0, size, size, 1)
        records.append((names.index(b".riscv.attributes"), kind, 0, 0, pos, size, 0, 0, 1, 0))
        result.extend(attributes)
    table = len(result)
    for record in records:
        result.extend(struct.pack("<IIQQQQIIQQ", *record))
    struct.pack_into("<Q", result, 40, table)
    struct.pack_into("<HHH", result, 58, 64, len(records), 4)
    struct.pack_into("<IIQQQQQQ", result, 64, 1, 5, 0, 0x1000, 0x1000, load_size, load_size + 16, 0x1000)
    return bytes(result)


def macho(code=b"\xc0\x03\x5f\xd6", data=b"abc", debug=b"debug", export_data=None):
    size = 72 + 2 * 80
    commands_size = size + (16 if export_data is not None else 0)
    result = bytearray(struct.pack("<IIIIIIII", 0xfeedfacf, 0x100000c, 0, 2, 1 + int(export_data is not None), commands_size, 0, 0))
    offset = 32 + commands_size
    result.extend(struct.pack("<II16sQQQQiiII", 0x19, size, b"__TEXT", 0x1000, 0x1000, 0, offset + len(code) + len(data), 5, 5, 2, 0))
    for label, address, pos, raw, flags in [(b"__text", 0x1000, offset, code, 0x80000400),
                                          (b"__const", 0x2000, offset + len(code), data, 0)]:
        result.extend(struct.pack("<16s16sQQIIIIIIII", label, b"__TEXT", address, len(raw), pos, 2, 0, 0, flags, 0, 0, 0))
    if export_data is not None:
        result.extend(struct.pack("<IIII", 0x80000033, 16, offset + len(code) + len(data), len(export_data)))
    result.extend(code + data + (export_data or b"") + debug)
    return bytes(result)


class SymbolCompanionTests(unittest.TestCase):
    def compare(self, actual, companion):
        with tempfile.TemporaryDirectory() as directory:
            a, b = Path(directory) / "artifact", Path(directory) / "companion"
            a.write_bytes(actual); b.write_bytes(companion)
            return verify_companion(a, b)

    def test_elf_debug_removal_preserves_runtime(self):
        self.assertEqual(self.compare(elf(debug=b""), elf())["runtime_sections"], 3)

    def test_elf_nonallocated_section_order_preserves_runtime(self):
        actual = bytearray(elf())
        table, = struct.unpack_from("<Q", actual, 40)
        strings = bytes(actual[table + 4 * 64:table + 5 * 64])
        debug = bytes(actual[table + 5 * 64:table + 6 * 64])
        actual[table + 4 * 64:table + 5 * 64] = debug
        actual[table + 5 * 64:table + 6 * 64] = strings
        struct.pack_into("<H", actual, 62, 5)
        self.assertEqual(self.compare(actual, elf())["runtime_sections"], 3)

    def test_elf_changed_file_type_is_rejected(self):
        actual = bytearray(elf())
        struct.pack_into("<H", actual, 16, 3)
        with self.assertRaisesRegex(RuntimeError, "layout mismatch"):
            self.compare(actual, elf())

    def test_elf_zero_initialized_tls_file_offset_preserves_runtime(self):
        self.assertEqual(self.compare(elf(tls_offset=0x90), elf(tls_offset=0x80))["runtime_sections"], 3)

    def test_elf_initialized_tls_file_offset_is_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "layout mismatch"):
            self.compare(elf(tls_offset=0x90, tls_size=1), elf(tls_offset=0x80, tls_size=1))

    def test_elf_zero_initialized_tls_memory_size_is_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "mismatch"):
            self.compare(elf(tls_offset=0x80, tls_memory=32), elf(tls_offset=0x80))

    def test_elf_zero_initialized_tls_address_alignment_and_permissions_are_rejected(self):
        for field, fmt, value in [(16, "<Q", 0x4001), (48, "<Q", 16), (4, "<I", 6)]:
            with self.subTest(field=field):
                original = elf(tls_offset=0x80)
                actual = bytearray(original)
                struct.pack_into(fmt, actual, 120 + field, value)
                with self.assertRaisesRegex(RuntimeError, "mismatch"):
                    self.compare(actual, original)

    def test_elf_riscv_unmapped_attributes_can_move(self):
        self.assertEqual(self.compare(elf(debug=b"", attributes=b"Aabc"), elf(attributes=b"Aabc"))["runtime_sections"], 3)

    def test_elf_riscv_changed_attributes_are_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "layout mismatch"):
            self.compare(elf(debug=b"", attributes=b"Adef"), elf(attributes=b"Aabc"))

    def test_elf_riscv_only_matching_unmapped_attributes_can_move(self):
        for field, fmt, value in [(120 + 4, "<I", 6), (120 + 16, "<Q", 0x2000), (18, "<H", 62)]:
            with self.subTest(field=field):
                actual = bytearray(elf(debug=b"", attributes=b"Aabc"))
                companion = bytearray(elf(attributes=b"Aabc"))
                for image in (actual, companion):
                    struct.pack_into(fmt, image, field, value)
                with self.assertRaisesRegex(RuntimeError, "layout mismatch"):
                    self.compare(actual, companion)

    def test_elf_changed_code_or_padding_is_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "mismatch"):
            self.compare(elf(code=b"\xc3\xcc"), elf(code=b"\xc3\x90"))

    def test_elf_changed_data_is_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "mismatch"):
            self.compare(elf(data=b"abd"), elf())

    def test_elf_changed_executable_padding_outside_sections_is_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "layout mismatch"):
            self.compare(elf(padding=b"\xcc"), elf())

    def test_elf_changed_address_is_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "section mismatch: .text"):
            self.compare(elf(address=0x1001), elf())

    def test_elf_changed_entry_is_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "layout mismatch"):
            self.compare(elf(entry=0x1001), elf())

    def test_macho_removed_linkedit_bytes_preserve_runtime(self):
        self.assertEqual(self.compare(macho(debug=b""), macho())["runtime_sections"], 2)

    def test_macho_changed_code_is_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "section mismatch: __TEXT,__text"):
            self.compare(macho(code=b"\0" * 4), macho())

    def test_macho_changed_data_is_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "section mismatch: __TEXT,__const"):
            self.compare(macho(data=b"abd"), macho())

    def test_macho_changed_segment_permissions_are_rejected(self):
        actual = bytearray(macho())
        struct.pack_into("<i", actual, 32 + 60, 7)
        with self.assertRaisesRegex(RuntimeError, "layout mismatch"):
            self.compare(actual, macho())

    def test_truncated_command_or_section_is_rejected(self):
        for data in [macho()[:64], elf()[:-1]]:
            with self.assertRaisesRegex(RuntimeError, "beyond the file"):
                sections(data)

    def test_unsupported_format_is_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "ELF64 or Mach-O64"):
            sections(b"unsupported")

    def test_macho_export_order_preserves_symbol_targets(self):
        first = b"\0\2a\0\x08b\0\x0c\x02\0\x10\0\x02\0\x20\0"
        reordered = b"\0\2b\0\x08a\0\x0c\x02\0\x20\0\x02\0\x10\0"
        self.assertEqual(exports(first), exports(reordered))
        self.assertNotEqual(exports(first), exports(reordered.replace(b"\x20", b"\x21")))

    def test_macho_export_cycles_are_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "invalid Mach-O export trie"):
            exports(b"\0\1a\0\0")

    def test_macho_removed_internal_exports_are_allowed(self):
        trie = b"\0\2a\0\x08b\0\x0c\x02\0\x10\0\x02\0\x20\0"
        self.assertEqual(self.compare(macho(export_data=b"\0\0"), macho(export_data=trie))["retained_exports"], 0)

    def test_macho_changed_export_target_is_rejected(self):
        trie = b"\0\2a\0\x08b\0\x0c\x02\0\x10\0\x02\0\x20\0"
        with self.assertRaisesRegex(RuntimeError, "export mismatch"):
            self.compare(macho(export_data=trie.replace(b"\x20", b"\x21")), macho(export_data=trie))

    def test_macho_added_export_is_rejected(self):
        trie = b"\0\2a\0\x08b\0\x0c\x02\0\x10\0\x02\0\x20\0"
        with self.assertRaisesRegex(RuntimeError, "export mismatch"):
            self.compare(macho(export_data=trie), macho(export_data=b"\0\0"))


if __name__ == "__main__":
    unittest.main()
