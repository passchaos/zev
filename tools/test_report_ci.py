"""Preserve complete runtime evidence within GitHub's annotation limits."""
import unittest

from report_ci import notice_messages


class ReportingTests(unittest.TestCase):
    def test_scalar_groups_include_every_type_and_backend(self):
        kinds = ["u8", "i8", "u16", "i16", "u32", "i32", "u64", "i64", "usize", "isize", "f32", "f64"]
        lines = []
        for identity, mode, profile in [("a" * 64, "direct", "base"), ("b" * 64, "runtime", "x86_v3")]:
            for index, kind in enumerate(kinds):
                prefix = "1/3 consumer.test.matrix..." if index == 0 else ""
                backend = "stage2_llvm" if kind.startswith("f") else "stage2_x86_64"
                lines.append(f"{prefix}scalar_abi type={kind} mode={mode} selected={profile} backend={backend} cases=1260 id={identity}")
        reports = notice_messages("\n".join(lines))
        self.assertEqual(2, len(reports))
        for report, profile in zip(reports, ["base", "x86_v3"]):
            self.assertIn("types=12 cases=15120", report)
            for kind in kinds:
                self.assertIn(kind + ":" + profile, report)
            self.assertIn("backends=stage2_x86_64,stage2_llvm", report)

    def test_other_workload_evidence_is_preserved(self):
        selected = "countStarts selected=x86_v3 calls=1 source=cpuid_cpuinfo"
        identified = "arm_linux inputs=4112 id=" + "c" * 64
        self.assertEqual([selected, identified], notice_messages("unrelated output\n" + selected + "\n" + identified))

    def test_partial_scalar_reports_do_not_claim_missing_types(self):
        report = notice_messages("scalar_abi type=f64 mode=runtime selected=base backend=stage2_llvm cases=9 id=" + "d" * 64)[0]
        self.assertIn("types=1 cases=9 profiles=f64:base", report)
        self.assertNotIn("types=12", report)


if __name__ == "__main__":
    unittest.main()
