"""Capture and verify one CI run's release matrix without downloading binaries."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess

from release_report_checks import Reports, RVV_CPUS, build_ids, cases, digest, guest, linked, read_json, require, sha256


RUNNERS = {"ubuntu-latest": ("Linux", "X64", "x86_64", "linux"),
           "ubuntu-24.04-arm": ("Linux", "ARM64", "aarch64", "linux"),
           "macos-latest": ("macOS", "ARM64", "aarch64", "macos"),
           "windows-latest": ("Windows", "X64", "x86_64", "windows")}
OPTIMIZATIONS = ("ReleaseSafe", "ReleaseFast")
REQUIRED_JOBS = ("test", "thread-plan", "sve", "rvv-foundation", "rvv-guest", "x86-hotplug-guest")
SCHEMA = "zev.release-evidence-receipt/1"
NATIVE_REQUIRED = ("unit_tests", "kernel_contracts", "scalar_abi", "layouts", "workloads", "fetched_archive", "static_libraries")


def matrix():
    rows = {}
    for runner in ("ubuntu-latest", "macos-latest", "windows-latest"):
        steps = NATIVE_REQUIRED
        if runner != "windows-latest":
            steps += ("linked_isa", "hotpath", "stripped")
        if runner == "ubuntu-latest":
            steps += ("wasm", "qemu", "restricted", "profiles", "arm_exec", "arm_abi", "arm_hotpath", "lto")
        elif runner == "macos-latest":
            steps += ("neon",)
        rows[f"native-{runner}"] = ("native", runner, "ReleaseSafe", steps)
    for optimize in OPTIMIZATIONS:
        for runner in RUNNERS:
            steps = ("ownership",)
            if runner != "windows-latest":
                steps += ("fork", "migration", "thread_isa")
            if runner == "ubuntu-latest":
                steps += ("affinity",)
            rows[f"thread-{runner}-{optimize}"] = ("thread", runner, optimize, steps)
        for family, steps in {"sve": ("compile_audit", "execute"), "rvv-foundation": ("compile_audit", "execute"),
                              "rvv-guest": ("compile_audit", "execute", "stripped_lto", "migration"),
                              "x86-hotplug": ("compile_audit", "execute")}.items():
            rows[f"{family}-{optimize}"] = (family, "ubuntu-latest", optimize, steps)
    return rows


def verify_wasm(reports):
    scalar = reports.artifact("zig-out/bin/zev-wasm32-wasi-scalar-tests.wasm")
    simd = reports.artifact("zig-out/bin/zev-wasm32-wasi-simd-tests.wasm")
    require(scalar != simd, "Wasm: scalar and SIMD128 modules are identical")
    execution = reports.report("wasm-execution", ".zig-cache/o/*/wasm_execution.json", "zev.wasm-execution/1")
    actual = [(row["case"], row["module_sha256"], row["exit_code"]) for row in execution["cases"]]
    require(execution["optimize"] == "Debug" and len(actual) == 3 and
            actual[:2] == [("scalar_without_simd", scalar, 0), ("simd_enabled", simd, 0)] and
            actual[2][:2] == ("simd_disabled_rejection", simd) and actual[2][2] != 0 and
            all(row["tests_passed"] > 0 for row in execution["cases"][:2]),
            "Wasm: incomplete or mismatched scalar/SIMD execution")


def verify_native(reports, target):
    _, system, _ = target
    ext = ".exe" if system == "windows" else ""
    for index in (0, 1):
        program = f"zig-out/bin/zev-kernel-audit-{index}{ext}"
        artifact = reports.artifact(program)
        execution = reports.report(f"native-consumer-{index}", None, "zev.native-kernel-execution/1", artifact,
                                   native_consumer=program)
        require(execution["exit_code"] == 0 and len(build_ids(execution)) == 1, "native: missing executed build identity")
        if system != "windows":
            linked(reports, f"native-isa-{index}", artifact, target, execution)
    if system == "linux":
        verify_wasm(reports)
    if system == "macos":
        layout = reports.artifact("zig-out/bin/zev-interleaved-codegen")
        codegen = reports.report("neon-codegen", "zig-out/interleaved_codegen.json", "zev.interleaved-codegen/1", layout)
        require(codegen["os"] == "macos" and len(codegen["kernels"]) == 21, "NEON: missing macOS layout instruction checks")


def verify_thread(reports, target):
    arch, system, _ = target
    ext = ".exe" if system == "windows" else ""
    artifact = reports.artifact("zig-out/bin/zev-thread-plan" + ext)
    execution = reports.report("thread-execution", "zig-out/thread-plan/execution.json", "zev.thread-plan-execution/1", artifact)
    cases(execution, "mode", [("good", 0), ("bad", 77), ("bad-direct", 77)])
    require(len(build_ids(execution)) == 2, "thread: missing direct or scoped build identity")
    if system == "windows":
        return
    isa = linked(reports, "thread-isa", artifact, target, execution)
    fork = reports.report("thread-fork", "zig-out/thread-fork/execution.json", "zev.thread-fork/1", artifact)
    cases(fork, "mode", [(mode, 0) for mode in ("fork", "fork-direct", "fork-bad", "fork-bad-direct")])
    require(build_ids(fork) == build_ids(execution), "thread: fork report used different Plans")
    migration_binary = reports.artifact("zig-out/bin/zev-thread-migration")
    migration = reports.report("thread-migration", "zig-out/thread-migration/execution.json", "zev.thread-migration/1", migration_binary)
    require(migration["mode"] == ("probe" if system == "linux" else "driver"), "thread: wrong migration execution mode")
    cases(migration, "mode", [("good", 0), ("bad", 77)])
    linked(reports, "thread-migration-isa", migration_binary, target, migration)
    if target[:2] == ("x86_64", "linux"):
        affinity = reports.report("thread-affinity", "zig-out/thread-affinity/execution.json", "zev.thread-affinity/1", artifact)
        ids = build_ids(affinity)
        require(affinity["exit_code"] == 0 and len(ids) == 2 and ids <= set(isa["build_ids"]) and
                len(ids & build_ids(execution)) == 1 and
                "changed_online=injected fallback_calls=1 force=rejected facts=floor" in affinity["output"],
                "thread: incomplete or unrelated Linux affinity evidence")


def verify_reports(row, reports):
    family, runner, opt, _ = row
    target = (*RUNNERS[runner][2:], opt)
    if family == "native":
        verify_native(reports, target)
    elif family == "thread":
        verify_thread(reports, target)
    elif family == "sve":
        artifact = reports.artifact("zig-out/bin/zev-sve-execution")
        execution = reports.report("sve-execution", "zig-out/sve-evidence/execution.json", "zev.sve-execution/1", artifact)
        cases(execution, "cpu", [(cpu, 0) for cpu in ("max,sve-max-vq=1", "max,sve-max-vq=2", "max,sve-max-vq=4", "cortex-a53")])
        require(build_ids(execution) == {execution["build_id"]}, "SVE: inconsistent executed build identity")
        linked(reports, "sve-isa", artifact, ("aarch64", "linux", opt), execution)
    elif family == "rvv-foundation":
        artifact = reports.artifact("zig-out/bin/zev-rvv-state")
        execution = reports.report("rvv-state", "zig-out/rvv-evidence/state.json", "zev.rvv-state-execution/1", artifact)
        cases(execution, "cpu", [(cpu, 0) for cpu in RVV_CPUS])
        object_sha = reports.artifact("zig-out/lib/zev-rvv-intrinsics.o")
        isa = reports.report("rvv-object-isa", ".zig-cache/o/*/rvv_object_audit.json", "zev.rvv-object/1", object_sha,
                             field="object_sha256")
        require(isa["configuration"]["arch"] == "riscv64" and isa["configuration"]["optimize"] == opt and
                isa["low_report_rejected"] is True and isa["instructions"] > 0, "RVV: mismatched object ISA report")
    elif family == "rvv-guest":
        target = ("riscv64", "linux", opt)
        base = guest(reports, "rvv-guest", "zev-rvv-guest", "zig-out/rvv-guest/initramfs.gz", "zev.rvv-guest-execution/1",
                     "zev.rvv-initramfs/1", RVV_CPUS, target)
        require(base["configuration"]["strip"] is False and base["configuration"]["lto"] == "none" and
                {obj["profile"] for obj in base["objects"]} == {"base", "riscv_v"} and
                {entry["profile"] for entry in base["linked"]} == {"base", "riscv_v"},
                "RVV: missing unstripped baseline and specialized object closure")
        for lto in ("none", "full", "thin"):
            stripped = guest(reports, f"rvv-{lto}-stripped", f"zev-rvv-guest-{lto}-stripped",
                             f"zig-out/rvv-guest/{lto}/initramfs.gz", "zev.rvv-guest-execution/1",
                             "zev.rvv-initramfs/1", RVV_CPUS, target, stripped_lto=lto)
            require(stripped["build_ids"] == base["build_ids"] and stripped["objects"] == base["objects"],
                    f"RVV {lto}: consumer LTO changed the independently compiled kernel objects")
            companion = base["artifact_sha256"] if lto == "none" else reports.artifact(f"zig-out/rvv-guest/symbols/{lto}")
            require(stripped["symbol_companion"]["sha256"] == companion,
                    f"RVV {lto}: stripped consumer did not use the recorded unstripped companion")
        guest(reports, "rvv-migration", "zev-thread-migration-guest", "zig-out/rvv-guest/migration/initramfs.gz",
              "zev.thread-migration-guest/1", "zev.rvv-initramfs/1", [RVV_CPUS[0], RVV_CPUS[-1]], target)
    else:
        guest(reports, "x86-hotplug", "zev-x86-hotplug-guest", "zig-out/x86-hotplug/initramfs.gz",
              "zev.x86-hotplug-execution/1", "zev.x86-hotplug-initramfs/1", ["v2", "base", "mixed"], target, field="mode")


def required_steps(steps, names):
    actual = {name: steps.get(name, {}).get("outcome", "not_run") for name in names}
    failures = [f"{name}={status}" for name, status in actual.items() if status != "success"]
    require(not failures, "required steps did not pass: " + ", ".join(failures))
    return actual


def capture(configuration, row, identity, root):
    require((os.environ["RUNNER_OS"], os.environ["RUNNER_ARCH"]) == RUNNERS[row[1]][:2], "wrong runner for " + configuration)
    zig = subprocess.check_output(["zig", "version"], text=True).strip()
    require(zig == "0.16.0", "unexpected Zig version: " + zig)
    steps = required_steps(json.loads(os.environ["ZEV_RELEASE_STEPS"]), row[3])
    reports = Reports(root=root)
    verify_reports(row, reports)
    return {"schema": SCHEMA, **identity, "configuration": configuration, "runner": list(RUNNERS[row[1]][:2]),
            "zig": zig, "steps": steps, "artifacts": reports.artifacts, "reports": reports.reports}


def verify_matrix(directory, identity, needs):
    broken = [job for job in REQUIRED_JOBS if needs.get(job, {}).get("result") != "success"]
    require(not broken, "required matrix jobs did not succeed: " + ", ".join(broken))
    expected = matrix()
    found = {item.name.removeprefix("release-evidence-"): item for item in directory.glob("release-evidence-*")}
    missing = sorted(set(expected) - set(found))
    unexpected = sorted(set(found) - set(expected))
    require(not missing and not unexpected, f"receipt coverage mismatch, missing={missing}, unexpected={unexpected}")
    results = []
    for configuration, row in sorted(expected.items()):
        path = found[configuration] / "receipt.json"
        record = read_json(path)
        try:
            require(record["schema"] == SCHEMA and record["configuration"] == configuration, "mismatched receipt identity")
            require(record["commit"] == identity["commit"] and record["run_id"] == identity["run_id"], "stale commit or workflow run")
            require(type(record["attempt"]) is int and 1 <= record["attempt"] <= identity["attempt"], "invalid workflow attempt")
            require(record["runner"] == list(RUNNERS[row[1]][:2]) and record["zig"] == "0.16.0", "mismatched runner or compiler")
            require(record["steps"] == dict.fromkeys(row[3], "success"), "failed, skipped or missing required step")
            reports = Reports(artifacts=record["artifacts"], reports=record["reports"])
            verify_reports(row, reports)
            reports.verify_consumed()
        except (KeyError, TypeError, ValueError, RuntimeError) as error:
            raise RuntimeError(f"{configuration}: {error}") from error
        results.append({"configuration": configuration, "attempt": record["attempt"], "receipt_sha256": sha256(path),
                        "artifacts": record["artifacts"]})
    return {"schema": "zev.release-evidence/1", "status": "passed", **identity, "configurations": results}


def main():
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(dest="command", required=True)
    record = commands.add_parser("capture")
    record.add_argument("--configuration", required=True, choices=sorted(matrix()))
    record.add_argument("--root", type=Path, default=Path("."), help="Directory containing this configuration's zig-out")
    record.add_argument("--output", required=True, type=Path)
    verify = commands.add_parser("verify")
    verify.add_argument("--directory", required=True, type=Path)
    verify.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    commit = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
    try:
        require(commit == os.environ["GITHUB_SHA"] and re.fullmatch(r"[0-9a-f]{40}", commit), "checkout does not match workflow commit")
        require(subprocess.run(["git", "diff", "--quiet", "HEAD", "--"]).returncode == 0, "tracked checkout has changed")
        identity = {"commit": commit, "run_id": os.environ["GITHUB_RUN_ID"], "attempt": int(os.environ["GITHUB_RUN_ATTEMPT"])}
        if args.command == "capture":
            result = capture(args.configuration, matrix()[args.configuration], identity, args.root.resolve())
        else:
            result = verify_matrix(args.directory, identity, json.loads(os.environ["ZEV_RELEASE_NEEDS"]))
    except (KeyError, ValueError, TypeError, RuntimeError, OSError, subprocess.SubprocessError) as error:
        raise SystemExit(f"release evidence: {error}") from error
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    print(f"release evidence {args.command} passed for {commit} run={identity['run_id']}")


if __name__ == "__main__":
    main()
