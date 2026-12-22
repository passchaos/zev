"""Regression tests for missing, stale, skipped, and mismatched release evidence."""
import copy
import gzip
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

from check_archive_package import SOURCE, write_source
from release_evidence import (REQUIRED_JOBS, RUNNERS, SCHEMA, SUMMARY_SCHEMA, matrix, required_steps, verify_archive,
                              verify_matrix, verify_native, verify_reports, verify_source, verify_source_agreement, verify_wasm)
from release_report_checks import Reports, linked, sha256
from release_source import ARCHIVE, MANIFEST, SOURCE_DIR, prepare


class ReleaseEvidenceTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.directory = Path(temp.name)
        self.identity = {"commit": "a" * 40, "run_id": "42", "attempt": 2}
        self.needs = {job: {"result": "success"} for job in REQUIRED_JOBS}
        self.candidate = {"archive_sha256": "c" * 64, "archive_bytes": 42}

    def test_unrun_step_and_failed_matrix_are_rejected(self):
        for steps in ({}, {"execute": {"outcome": "skipped"}},
                      {"execute": {"outcome": "failure", "conclusion": "success"}}):
            with self.subTest(steps=steps), self.assertRaisesRegex(RuntimeError, "required steps did not pass"):
                required_steps(steps, ("execute",))
        self.needs["rvv-guest"] = {"result": "cancelled"}
        with self.assertRaisesRegex(RuntimeError, "rvv-guest"):
            verify_matrix(self.directory, self.identity, self.needs, self.candidate)

    def test_missing_and_unexpected_matrix_rows_are_rejected(self):
        (self.directory / "release-evidence-extra").mkdir()
        with self.assertRaisesRegex(RuntimeError, "missing=.*sve-ReleaseSafe.*unexpected=.*extra"):
            verify_matrix(self.directory, self.identity, self.needs, self.candidate)

    def test_mixed_hotplug_receipt_preserves_real_report_chain(self):
        evidence = Path(__file__).resolve().parents[1] / "docs/evidence/x86_hotplug_guest"
        execution = json.loads((evidence / "mixed_ReleaseSafe.json").read_text())
        isa = json.loads((evidence / "mixed_ReleaseSafe_isa.json").read_text())
        assembly = execution["initramfs"]
        artifacts = {"zig-out/bin/zev-x86-hotplug-guest": assembly["artifact_sha256"],
                     "zig-out/x86-hotplug/initramfs.gz": assembly["archive_sha256"]}
        reports = {"x86-hotplug-initramfs": assembly, "x86-hotplug-execution": execution, "x86-hotplug-isa": isa}
        row = matrix()["x86-hotplug-ReleaseSafe"]
        receipt = Reports(artifacts=artifacts, reports=reports)
        verify_reports(row, receipt)
        receipt.verify_consumed()
        for mutate, error in [
            (lambda record: record["x86-hotplug-initramfs"].update(archive_sha256="c" * 64), "initramfs digest"),
            (lambda record: record["x86-hotplug-execution"]["cases"].pop(), "unexecuted cases"),
            (lambda record: record["x86-hotplug-isa"]["configuration"].update(optimize="ReleaseFast"), "wrong audit configuration"),
            (lambda record: record["x86-hotplug-isa"].update(build_ids=["b" * 64]), "executed Plan identity"),
        ]:
            changed = copy.deepcopy(reports)
            mutate(changed)
            with self.subTest(error=error), self.assertRaisesRegex(RuntimeError, error):
                verify_reports(row, Reports(artifacts=artifacts, reports=changed))

    def test_wasm_digest_and_engine_rejection_are_required(self):
        root = Path(__file__).resolve().parents[1] / "docs/evidence/interleaved"
        execution = json.loads((root / "wasm_debug_execution.json").read_text())
        artifacts = {f"zig-out/bin/zev-wasm32-wasi-{mode}-tests.wasm": row["module_sha256"]
                     for mode, row in zip(("scalar", "simd"), execution["cases"])}
        verify_wasm(Reports(artifacts=artifacts, reports={"wasm-execution": execution}))
        execution["cases"][2]["exit_code"] = 0
        with self.assertRaisesRegex(RuntimeError, "incomplete or mismatched"):
            verify_wasm(Reports(artifacts=artifacts, reports={"wasm-execution": execution}))

    def test_native_pe_execution_without_claiming_isa(self):
        artifacts, reports = {}, {}
        for index in (0, 1):
            artifact = str(index) * 64
            artifacts[f"zig-out/bin/zev-kernel-audit-{index}.exe"] = artifact
            reports[f"native-consumer-{index}"] = {"schema": "zev.native-kernel-execution/1", "status": "passed",
                                                  "artifact_sha256": artifact, "exit_code": 0,
                                                  "output": f"build_id={artifact} selected=base\n"}
        verify_native(Reports(artifacts=artifacts, reports=reports), ("x86_64", "windows", "ReleaseSafe"))
        with self.assertRaises(KeyError):
            verify_native(Reports(artifacts=artifacts, reports=reports), ("x86_64", "linux", "ReleaseSafe"))

    def test_audit_cannot_be_rebound_to_another_binary(self):
        reports = Reports(artifacts={}, reports={"isa": {"schema": "zev.audit/2", "status": "passed", "artifact_sha256": "a" * 64}})
        with self.assertRaisesRegex(RuntimeError, "mismatched report"):
            linked(reports, "isa", "b" * 64, ("x86_64", "linux", "ReleaseSafe"), {})

    def test_stripped_rvv_requires_the_requested_lto_and_verified_companion(self):
        source = Path(__file__).resolve().parents[1] / "docs/evidence/rvv_runtime/ReleaseSafe-isa.json"
        isa = json.loads(source.read_text())
        artifact = isa["artifact_sha256"]
        execution = {"output": f"build_id={isa['build_id']}\n"}
        isa["configuration"].update(strip=True, lto="full")
        isa["symbol_companion"] = {"sha256": "c" * 64, "runtime_sha256": "d" * 64,
                                   "loader_sha256": "e" * 64, "runtime_sections": 12}
        target = ("riscv64", "linux", "ReleaseSafe")
        self.assertEqual(linked(Reports(artifacts={}, reports={"isa": isa}), "isa", artifact, target, execution,
                                stripped_lto="full"), isa)
        with self.assertRaisesRegex(RuntimeError, "mismatched report"):
            linked(Reports(artifacts={}, reports={"isa": isa}), "isa", artifact, target, execution,
                   stripped_lto="thin")
        isa["symbol_companion"]["sha256"] = artifact
        with self.assertRaisesRegex(RuntimeError, "distinct verified symbol companion"):
            linked(Reports(artifacts={}, reports={"isa": isa}), "isa", artifact, target, execution,
                   stripped_lto="full")

    def test_stale_commit_or_run_and_skipped_steps_fail_before_verifying_reports(self):
        expected = matrix()
        for configuration in expected:
            (self.directory / f"release-evidence-{configuration}").mkdir()
        first = min(expected)
        row = expected[first]
        path = self.directory / f"release-evidence-{first}" / "receipt.json"
        record = {"schema": SCHEMA, **self.identity, "configuration": first, "runner": list(RUNNERS[row[1]][:2]),
                  "zig": "0.16.0", "steps": dict.fromkeys(row[3], "success")}
        for problem, error in [({"commit": "b" * 40}, "stale commit"), ({"run_id": "41"}, "workflow run"),
                               ({"attempt": 3}, "invalid workflow attempt"), ({"steps": {}}, "missing required step")]:
            path.write_text(json.dumps({**record, **problem}))
            with self.subTest(error=error), self.assertRaisesRegex(RuntimeError, error):
                verify_matrix(self.directory, self.identity, self.needs, self.candidate)

    def test_source_archive_consumer_needs_the_candidate_and_executed_build_ids(self):
        root = Path(__file__).resolve().parents[1] / "docs/evidence/archive_package"
        execution = json.loads((root / "validation.json").read_text())
        execution["archive_origin"] = "release_candidate"
        artifact = f"{SOURCE_DIR}/{ARCHIVE}"
        artifacts = {artifact: execution["archive_sha256"]}
        reports = {"archive-consumer": execution}
        verified = Reports(artifacts=artifacts, reports=reports)
        self.assertEqual(verify_archive(verified, "macos", execution["commit"]),
                         (execution["archive_sha256"], execution["archive_bytes"], execution["package_hash"],
                          execution["business_source_sha256"]))
        verified.verify_consumed()
        with self.assertRaisesRegex(RuntimeError, "mismatched report"):
            verify_archive(Reports(artifacts={artifact: "a" * 64}, reports=reports), "macos", execution["commit"])
        for update, message in (
            (lambda changed: changed.update(archive_origin="git_archive"), "isolated candidate"),
            (lambda changed: changed["results"][0].update(output=""), "executed build identity"),
            (lambda changed: changed["results"].pop(), "execution cases"),
        ):
            changed = copy.deepcopy(execution)
            update(changed)
            with self.assertRaisesRegex(RuntimeError, message):
                verify_archive(Reports(artifacts=artifacts, reports={"archive-consumer": changed}), "macos", execution["commit"])

    def test_native_receipts_require_the_same_archive_and_package(self):
        identity = self.candidate["archive_sha256"], self.candidate["archive_bytes"], "zev-hash", "f" * 64
        self.assertEqual(verify_source_agreement([identity] * 3, self.candidate), "zev-hash")
        with self.assertRaisesRegex(RuntimeError, "lacks three"):
            verify_source_agreement([identity] * 2, self.candidate)
        with self.assertRaisesRegex(RuntimeError, "differs from the release candidate"):
            verify_source_agreement([identity] * 2 + [("d" * 64, *identity[1:])], self.candidate)
        with self.assertRaisesRegex(RuntimeError, "package hash differs"):
            verify_source_agreement([identity] * 2 + [(*identity[:2], "zev-other", identity[3])], self.candidate)
        with self.assertRaisesRegex(RuntimeError, "business source hash differs"):
            verify_source_agreement([identity] * 2 + [(*identity[:3], "d" * 64)], self.candidate)

    def test_generated_business_source_uses_lf_bytes_on_every_host(self):
        source = self.directory / "kernels.zig"
        write_source(source, SOURCE)
        self.assertEqual(source.read_bytes(), SOURCE.encode("utf-8"))
        self.assertNotIn(b"\r", source.read_bytes())

    def test_later_release_gate_rechecks_the_archive_and_workflow(self):
        repo = self.directory / "repo"
        repo.mkdir()
        subprocess.run(["git", "init", "-q", repo], check=True)
        (repo / "file").write_text("release content\n")
        subprocess.run(["git", "add", "file"], cwd=repo, check=True)
        subprocess.run(["git", "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                        "-c", "commit.gpgSign=false", "commit", "-qm", "candidate"], cwd=repo, check=True)
        directory = self.directory / "source"
        candidate = prepare(directory, repo)
        identity = {**self.identity, "commit": candidate["commit"]}
        summary = self.directory / "verified.json"
        rows = [{"configuration": name, "receipt_sha256": "e" * 64,
                 "artifacts": {f"{SOURCE_DIR}/{ARCHIVE}": candidate["archive_sha256"]}}
                for name in sorted(matrix())]
        evidence = {"schema": SUMMARY_SCHEMA, "status": "passed", **identity, "configurations": rows,
                    "source": {**candidate, "package_hash": "zev-hash"}}
        summary.write_text(json.dumps(evidence))
        verify_source(directory, summary, identity, repo)
        with self.assertRaisesRegex(RuntimeError, "workflow and commit"):
            verify_source(directory, summary, {**identity, "run_id": "43"}, repo)
        summary.write_text(json.dumps({**evidence, "configurations": rows[1:]}))
        with self.assertRaisesRegex(RuntimeError, "full receipt matrix"):
            verify_source(directory, summary, identity, repo)
        archive = directory / ARCHIVE
        archive.write_bytes(gzip.compress(b"not the checkout", mtime=0))
        summary.write_text(json.dumps(evidence))
        with self.assertRaisesRegex(RuntimeError, "digest or size"):
            verify_source(directory, summary, identity, repo)
        candidate.update(archive_sha256=sha256(archive), archive_bytes=archive.stat().st_size)
        (directory / MANIFEST).write_text(json.dumps(candidate))
        evidence["source"].update(candidate)
        for row in rows:
            row["artifacts"][f"{SOURCE_DIR}/{ARCHIVE}"] = candidate["archive_sha256"]
        summary.write_text(json.dumps(evidence))
        with self.assertRaisesRegex(RuntimeError, "differ from the committed source"):
            verify_source(directory, summary, identity, repo)


if __name__ == "__main__":
    unittest.main()
