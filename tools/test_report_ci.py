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

    def test_rvv_fork_and_kernel_reports_fit_in_one_notice_per_plan(self):
        lines = []
        for identity in ["a" * 64, "b" * 64]:
            for cpu in ["rv64,v=true,vlen=128", "rv64,v=true,vlen=256", "rv64,v=true,vlen=512", "rv64,v=false"]:
                lines.extend([
                    f"thread_plan fork child cached_std=stale old_host=rejected old_plan=rejected fresh=passed id={identity} cpu={cpu}",
                    f"thread_plan fork mode=runtime stale_call=skipped parent=passed id={identity} cpu={cpu}",
                    f"rvv guest status=passed plan=thread build_id={identity} cpu={cpu} id={'c' * 64}",
                ])
        reports = notice_messages("\n".join(lines))
        self.assertEqual(2, len(reports))
        for report, expected in zip(reports, [lines[:12], lines[12:]]):
            self.assertEqual(expected, report.splitlines())

    def test_native_fork_and_incomplete_rvv_reports_are_preserved(self):
        native = "thread_plan fork mode=direct stale_call=blocked parent=passed id=" + "d" * 64
        missing = "rvv guest status=passed cpu=rv64,v=false"
        self.assertEqual([native], notice_messages(native + "\n" + missing))


if __name__ == "__main__":
    unittest.main()
