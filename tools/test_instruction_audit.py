"""Negative evidence for encoding-based ISA checks and the XGETBV guard."""
import unittest
from isa_audit.disassembly import Function, Instruction
from isa_audit import arm, x86
from audit_instructions import verify_identity


def function(name, address, chunks):
    result = Function(address, {name})
    for raw, text in chunks:
        raw = bytes.fromhex(raw)
        result.instructions.append(Instruction(address, raw, text))
        address += len(raw)
    return result


def guarded(mask=0x1C000000, invented=False, optimized=False, stack=False):
    base, raw = 0x1000, 0x2000
    chunks = [("b801000000", "mov eax,1"), ("31c9", "xor ecx,ecx"),
              ("b9ffffff1f", "mov ecx,0x1fffffff") if invented else ("0fa2", "cpuid")]
    if stack:
        chunks.extend([("894c2408", "mov [rsp+8],ecx"), ("8b4c2408", "mov ecx,[rsp+8]")])
    if optimized: chunks.extend([("f7d1", "not ecx"), ("f7c1" + mask.to_bytes(4, "little").hex(), "test ecx,mask")])
    else: chunks.extend([("81e1" + mask.to_bytes(4, "little").hex(), "and ecx,mask"), ("81f9" + mask.to_bytes(4, "little").hex(), "cmp ecx,mask")])
    chunks.append(("7506", "jne fail"))
    call_address = base + sum(len(bytes.fromhex(data)) for data, _ in chunks)
    chunks.extend([("e8" + (raw - call_address - 5).to_bytes(4, "little", signed=True).hex(), "call readXcr0"),
                   ("c3", "ret"), ("31c0", "xor eax,eax"), ("c3", "ret")])
    return {base: function("probe.readXcr0IfEnabled", base, chunks),
            raw: function("probe.readXcr0", raw, [("31c9", "xor ecx,ecx"), ("0f01d0", "xgetbv"), ("c3", "ret")])}


class InstructionAuditTests(unittest.TestCase):
    def test_identity_requires_real_data_symbol_and_exact_bytes(self):
        identity = "a" * 64
        mappings = {".rodata": (0x1000, 64, (), identity.encode())}
        verify_identity("00001000 g O .rodata 00000040 zev_build_id_test", mappings, "zev_build_id_test", identity)
        verify_identity("00001000 g O __TEXT,__const _zev_build_id_test", mappings, "zev_build_id_test", identity)
        for table in ["00001000 l df *ABS* 0 zev_build_id_test", "00001000 g O *UND* 0 zev_build_id_test", "00001000 g O .rodata 00000040 prefix_zev_build_id_test"]:
            with self.assertRaisesRegex(RuntimeError, "missing its exported"):
                verify_identity(table, mappings, "zev_build_id_test", identity)
        with self.assertRaisesRegex(RuntimeError, "bytes do not match"):
            verify_identity("00001000 g O .rodata 00000040 zev_build_id_test", mappings, "zev_build_id_test", "b" * 64)

    def test_avx2_encoding_requires_avx2(self):
        f = function("entry", 0x1000, [("c5fd fec1", "vpaddd ymm0,ymm0,ymm1")])
        self.assertEqual(x86.verify({f.address: f}, [f.address], ["avx2"]), 1)
        with self.assertRaisesRegex(RuntimeError, "avx2"):
            x86.verify({f.address: f}, [f.address], ["avx", "sse2"])

    def test_scalar_popcount_cannot_hide_behind_vector_width(self):
        f = function("entry", 0x1000, [("f30fb8c0", "popcnt eax,eax")])
        with self.assertRaisesRegex(RuntimeError, "popcnt"):
            x86.verify({f.address: f}, [f.address], ["sse2"])
        x86.verify({f.address: f}, [f.address], ["popcnt"])

    def test_v4_does_not_authorize_vpopcntdq(self):
        f = function("entry", 0x1000, [("62f2fd0855c1", "vpopcntq xmm0,xmm1")])
        with self.assertRaisesRegex(RuntimeError, "avx512vpopcntdq"):
            x86.verify({f.address: f}, [f.address], ["avx512f", "avx512vl"])
        x86.verify({f.address: f}, [f.address], ["avx512f", "avx512vl", "avx512vpopcntdq"])

    def test_bmi_instruction_is_checked_without_simd_registers(self):
        f = function("entry", 0x1000, [("c4e260f2c1", "andn eax,ebx,ecx")])
        with self.assertRaisesRegex(RuntimeError, "bmi"):
            x86.verify({f.address: f}, [f.address], ["avx2"])

    def test_xgetbv_real_cpuid_guard(self):
        self.assertEqual(x86.verify_guard(guarded())["guarded_edges"], 1)

    def test_xgetbv_guard_preserves_real_flags_through_stack(self):
        self.assertEqual(x86.verify_guard(guarded(stack=True))["guarded_edges"], 1)
        with self.assertRaisesRegex(RuntimeError, "XSAVE/OSXSAVE/AVX"):
            x86.verify_guard(guarded(stack=True, mask=0x0C000000))

    def test_xgetbv_optimized_not_test_guard(self):
        self.assertEqual(x86.verify_guard(guarded(optimized=True))["guarded_edges"], 1)
        with self.assertRaisesRegex(RuntimeError, "XSAVE/OSXSAVE/AVX"):
            x86.verify_guard(guarded(mask=0x0C000000, optimized=True))

    def test_xgetbv_missing_avx_guard_is_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "XSAVE/OSXSAVE/AVX"):
            x86.verify_guard(guarded(mask=0x0C000000))

    def test_xgetbv_invented_cpu_bits_are_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "XSAVE/OSXSAVE/AVX"):
            x86.verify_guard(guarded(invented=True))

    def test_xgetbv_outside_probe_is_rejected(self):
        functions = guarded()
        functions[0x3000] = function("unsafe", 0x3000, [("0f01d0", "xgetbv")])
        with self.assertRaisesRegex(RuntimeError, "outside its isolated"):
            x86.verify_guard(functions)

    def test_arm_dotprod_low_report_is_rejected(self):
        f = function("entry", 0x1000, [("00000000", "udot v0.4s, v1.16b, v2.16b")])
        with self.assertRaisesRegex(RuntimeError, "dotprod"):
            arm.verify({f.address: f}, [f.address], ["neon", "fp-armv8"], "linux")
        self.assertEqual(arm.verify({f.address: f}, [f.address], ["neon", "fp-armv8", "dotprod"], "linux"), 1)


if __name__ == "__main__":
    unittest.main()
