"""Bind release execution reports and ISA audits to the artifacts they tested."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def sha256(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def digest(value):
    return isinstance(value, str) and re.fullmatch(r"[0-9a-f]{64}", value) is not None


class Reports:
    """Use the same checks when capturing files and reviewing a receipt."""

    def __init__(self, root=None, artifacts=None, reports=None):
        self.root = root
        self.artifacts = {} if root is not None else dict(artifacts)
        self.reports = {} if root is not None else dict(reports)

    def artifact(self, path):
        if self.root is None:
            value = self.artifacts.pop(path)
        else:
            value = sha256(self.root / path)
            self.artifacts[path] = value
        require(digest(value), f"invalid artifact digest: {path}")
        return value

    def report(self, role, path, schema, artifact=None, field="artifact_sha256", status="passed",
               native_consumer=None, configuration=None):
        def applies(report):
            return (report.get("schema") == schema and (artifact is None or report.get(field) == artifact)
                    and all(report.get("configuration", {}).get(key) == value
                            for key, value in (configuration or {}).items()))

        if self.root is None:
            value = self.reports.pop(role)
        elif native_consumer is not None:
            process = subprocess.run([str(self.root / native_consumer)], capture_output=True, text=True, timeout=90)
            value = {"schema": schema, "status": "passed" if process.returncode == 0 else "failed",
                     "artifact_sha256": artifact, "exit_code": process.returncode,
                     "output": process.stdout + process.stderr}
            self.reports[role] = value
        else:
            if path.startswith(".zig-cache/"):
                cache = self.root / Path(os.environ.get("ZIG_LOCAL_CACHE_DIR", ".zig-cache"))
                files = sorted(cache.glob(path.removeprefix(".zig-cache/")))
            else:
                files = sorted(self.root.glob(path))
            candidates = [report for source in files if applies(report := read_json(source))]
            require(len(candidates) == 1, f"{role}: expected one report for {artifact or path}, found {len(candidates)}")
            value = candidates[0]
            self.reports[role] = value
        require(applies(value) and value.get("status") == status, f"{role}: failed or mismatched report")
        return value

    def verify_consumed(self):
        require(not self.artifacts and not self.reports, "unexpected artifact or report in receipt")


def cases(report, field, expected):
    actual = [(row[field], row["exit_code"]) for row in report["cases"]]
    require(actual == expected and all(row.get("output") for row in report["cases"]),
            f"{report['schema']}: mismatched or unexecuted cases: {actual}")


def build_ids(report):
    outputs = [row.get("output", "") for row in report.get("cases", [report])]
    return {value for output in outputs for value in re.findall(r"\b(?:id|build_id|thread_build)=([0-9a-f]{64})\b", output)}


def linked(reports, role, artifact, target, execution, *, stripped_lto=None):
    configuration = None if stripped_lto is None else {"strip": True, "lto": stripped_lto}
    report = reports.report(role, ".zig-cache/o/*/instruction_audit.json", "zev.audit/2", artifact,
                            configuration=configuration)
    config = report["configuration"]
    require((config["arch"], config["os"], config["optimize"]) == target, f"{role}: wrong audit configuration")
    require(report["objects"] and all(digest(obj["sha256"]) and obj["instructions"] > 0 for obj in report["objects"]),
            f"{role}: missing object ISA checks")
    require(report["linked"] and all(entry["instructions"] > 0 for entry in report["linked"]), f"{role}: missing final ISA checks")
    if stripped_lto is not None:
        companion = report.get("symbol_companion") or {}
        require(digest(companion.get("sha256")) and companion["sha256"] != artifact and
                digest(companion.get("runtime_sha256")) and digest(companion.get("loader_sha256")) and
                companion.get("runtime_sections", 0) > 0, f"{role}: missing distinct verified symbol companion")
    ids = build_ids(execution)
    require(ids and ids <= set(report["build_ids"]), f"{role}: executed Plan identity differs from final ISA audit")
    return report


RVV_CPUS = ["rv64,v=true,vlen=128,elen=64", "rv64,v=true,vlen=256,elen=64",
            "rv64,v=true,vlen=512,elen=64", "rv64,v=false"]


def guest(reports, role, binary, image, execution_schema, initramfs_schema, expected_cases, target, field="cpu",
          *, stripped_lto=None):
    artifact = reports.artifact("zig-out/bin/" + binary)
    archive = reports.artifact(image)
    assembly = reports.report(role + "-initramfs", image + ".json", initramfs_schema,
                              artifact, status="prepared")
    require(assembly["archive_sha256"] == archive and "init" in assembly["entries"],
            f"{role}: initramfs digest or init executable differs")
    if reports.root is not None:
        init = subprocess.check_output(["bsdtar", "-xOf", str(reports.root / image), "init"], timeout=30)
        require(hashlib.sha256(init).hexdigest() == artifact, f"{role}: archived /init differs from audited executable")
    execution = reports.report(role + "-execution", image.rsplit("/", 1)[0] + "/execution.json", execution_schema)
    executed_archive = execution.get("initramfs_sha256")
    if initramfs_schema == "zev.x86-hotplug-initramfs/1":
        require(execution["initramfs"] == assembly, f"{role}: execution used a different initramfs manifest")
        executed_archive = execution["initramfs"]["archive_sha256"]
    require(executed_archive == archive, f"{role}: execution used a different initramfs")
    cases(execution, field, [(cpu, 0) for cpu in expected_cases])
    return linked(reports, role + "-isa", artifact, target, execution, stripped_lto=stripped_lto)
