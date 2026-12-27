from pathlib import Path
import tempfile
import unittest

import benchmark_vort_integration as vort_bench


class VortIntegrationConfigTests(unittest.TestCase):
    def test_darwin_preserves_arm_pmull_default_cpu(self):
        self.assertEqual(vort_bench.default_cpu("Darwin", {"avx2", "vpclmulqdq"}), "baseline+aes+crc")

    def test_linux_selects_vpclmulqdq_when_avx2_and_vpclmulqdq_present(self):
        flags = {"sse4_2", "pclmulqdq", "avx2", "vpclmulqdq"}
        self.assertEqual(vort_bench.default_cpu("Linux", flags), "x86_64_v3+vpclmulqdq")

    def test_linux_falls_back_to_v3_pclmul_without_vpclmulqdq(self):
        self.assertEqual(vort_bench.default_cpu("Linux", {"sse4_2", "pclmulqdq", "avx2"}), "x86_64_v3+pclmul")
        self.assertEqual(vort_bench.default_cpu("Linux", {"sse4_2", "pclmulqdq", "vpclmulqdq"}), "x86_64_v3+pclmul")

    def test_linux_cpu_flags_parses_proc_cpuinfo(self):
        with tempfile.TemporaryDirectory() as tmp:
            cpuinfo = Path(tmp) / "cpuinfo"
            cpuinfo.write_text("processor\t: 0\nflags\t\t: fpu sse2 sse4_2 pclmulqdq avx2 vpclmulqdq\n")
            self.assertEqual(
                vort_bench.linux_cpu_flags(cpuinfo),
                {"fpu", "sse2", "sse4_2", "pclmulqdq", "avx2", "vpclmulqdq"},
            )

    def test_required_linux_flags_matches_requested_tier(self):
        self.assertEqual(
            vort_bench.required_linux_flags("x86_64_v2+pclmul"),
            {"pclmulqdq", "sse4_2"},
        )
        self.assertEqual(
            vort_bench.required_linux_flags("x86_64_v3+pclmul"),
            {"pclmulqdq", "sse4_2", "avx2"},
        )
        self.assertEqual(
            vort_bench.required_linux_flags("x86_64_v3+vpclmulqdq"),
            {"pclmulqdq", "sse4_2", "avx2", "vpclmulqdq"},
        )


if __name__ == "__main__":
    unittest.main()
