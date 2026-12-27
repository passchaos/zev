"""Time complete Vort format calls with and without Zev carryless-multiply CRC."""
import argparse
import base64
import bz2
from collections import defaultdict
from functools import partial
import gzip
from http.server import ThreadingHTTPServer
import json
from pathlib import Path
import platform
import re
import shutil
import statistics
import tempfile
import threading
import time

from check_archive_package import QuietHandler, command
from check_icuz_integration import cpu_brand, replace_once
from comparison.archive import write
from comparison.build import sha, text_size
from comparison.stats import paired, percentile
from freeze_vort_crc import GZIP_INPUTS, QEMU_FIXTURE, VORT, stored_chunks


CHECKSUM = Path("src/checksum.zig")
IEEE_HOOK = "pub fn crc32UpdateBest(previous: u32, input: []const u8) u32 {\n"
CASTAGNOLI_HOOK = "    pub fn update(self: *Crc32C, input: []const u8) void {\n"
DARWIN_CPU = "baseline+aes+crc"
QEMU_DECODED_SHA = "0dcde7c94a6d08ba49304eb929e45dbf9460e018db91060efd692cd516750824"


def linux_cpu_flags(cpuinfo=Path("/proc/cpuinfo")):
    for line in cpuinfo.read_text().splitlines():
        if line.startswith("flags"):
            return set(line.split(":", 1)[1].split())
    return set()


def default_cpu(system, flags):
    if system == "Darwin":
        return DARWIN_CPU
    if {"avx2", "vpclmulqdq"} <= flags:
        return "x86_64_v3+vpclmulqdq"
    return "x86_64_v3+pclmul"


def required_linux_flags(cpu_model):
    required = {"pclmulqdq"}
    if any(tag in cpu_model for tag in ("x86_64_v2", "x86_64_v3", "x86_64_v4", "sse4_2")):
        required.add("sse4_2")
    if any(tag in cpu_model for tag in ("x86_64_v3", "x86_64_v4", "avx2")):
        required.add("avx2")
    if "vpclmulqdq" in cpu_model:
        required.add("vpclmulqdq")
    return required


def apply_hooks(checksum):
    replace_once(checksum, IEEE_HOOK, IEEE_HOOK +
                 '    if (@import("integration_options").use_zev_crc and input.len >= 128)\n'
                 '        return @import("zev_format_crc").direct.ieee(previous, input);\n')
    replace_once(checksum, CASTAGNOLI_HOOK, CASTAGNOLI_HOOK +
                 '        if (@import("integration_options").use_zev_crc and input.len >= 128) {\n'
                 '            self.value = ~@import("zev_format_crc").direct.castagnoli(~self.value, input);\n'
                 '            return;\n'
                 '        }\n')


def build(args, paths, cpu_model, label, backend, observe=False):
    print("Build Vort", label, flush=True)
    directory, vort = paths
    prefix = directory / label
    optimize = "ReleaseSafe" if observe else "ReleaseFast"
    argv = [args.zig, "build", "install", f"-Dbackend={backend}", f"-Doptimize={optimize}", f"-Dcpu={cpu_model}",
            "-j1", "--prefix", prefix, "--global-cache-dir", directory / "global",
            "--cache-dir", directory / "cache", "--summary", "all"]
    if observe:
        argv.append("-Dobserve=true")
    elif backend != "original":
        argv += ["audit", f"-Daudit-python={args.audit_python}"]
        if args.objdump:
            argv.append(f"-Daudit-objdump={args.objdump}")
    started = time.monotonic()
    log = command(list(map(str, argv)), vort)
    executable = prefix / "bin/zev-vort-formats"
    identity = sha(executable)
    record = {"argv": list(map(str, argv)), "seconds": time.monotonic() - started, "exe_sha256": identity,
              "text_bytes": text_size(executable, args.objdump), "checksum_source_sha256": sha(vort / CHECKSUM), "log": log}
    if backend != "original" and not observe:
        for path in (directory / "cache").rglob("instruction_audit.json"):
            report = json.loads(path.read_text())
            if report.get("artifact_sha256") == identity and report["status"] == "passed":
                record["isa"] = report
                break
        else:
            raise RuntimeError("no final ISA report for the actual Vort consumer")
    return executable, record


def fixtures(vort, directory, original):
    cases = {}
    for filename in GZIP_INPUTS["validation"]:
        plain = vort / filename
        wire = directory / (plain.stem.lower() + ".gz")
        command([original, "encode", "gzip", plain, wire], vort)
        data = plain.read_bytes()
        if gzip.decompress(wire.read_bytes()) != data:
            raise RuntimeError("Vort gzip failed independent wire decode")
        chunks, _ = stored_chunks(wire.read_bytes(), data)
        cases[plain.stem.lower()] = ("gzip", wire, sum(len(chunk) >= 128 for chunk, _ in chunks), sha(plain))
    reference = vort / GZIP_INPUTS["validation"][0]
    for length in (127, 128, 129):
        plain = directory / str(length)
        plain.write_bytes(reference.read_bytes()[:length])
        wire = plain.with_suffix(".gz")
        command([original, "encode", "gzip", plain, wire], vort)
        chunks, _ = stored_chunks(wire.read_bytes(), plain.read_bytes())
        cases[f"gzip_{length}"] = ("gzip", wire, sum(len(chunk) >= 128 for chunk, _ in chunks), sha(plain))
    vhdx = directory / "qemu.vhdx"
    vhdx.write_bytes(bz2.decompress(base64.b64decode((vort / QEMU_FIXTURE).read_bytes())))
    cases["vhdx_open"] = ("vhdx_open", vhdx, 3, QEMU_DECODED_SHA)
    cases["vhdx_read"] = ("vhdx_read", vhdx, 3, QEMU_DECODED_SHA)
    return cases


def measure(args, cases, executables, candidate, directory):
    names = ("original", candidate, "withdrawn")
    rows, results = [], {}
    iterations = {name: 32_768 if name.startswith("gzip_") else 128 if case[0] == "gzip" else 512
                  for name, case in cases.items()}
    expected, samples = {}, defaultdict(list)
    case_names = tuple(cases)
    for round_no in range(args.rounds):
        order = names if round_no % 2 == 0 else names[::-1]
        offset = round_no // 2 % len(names)
        case_offset = round_no % len(cases)
        for name in case_names[case_offset:] + case_names[:case_offset]:
            op, path, _, _ = cases[name]
            for mode in order[offset:] + order[:offset]:
                sample = json.loads(command([executables[mode], "measure", op, path, str(iterations[name])], directory))
                expected.setdefault(name, sample["result"])
                if (sample["result"], sample["iterations"]) != (expected[name], iterations[name]) or sample["elapsed_ns"] <= 0:
                    raise RuntimeError(f"{name}: invalid format timing or output")
                samples[name, mode].append(sample["elapsed_ns"] / iterations[name])
                rows.append(dict(sample, case=name, mode=mode, round=round_no))
    for name, (op, path, _, _) in cases.items():
        values = {m: samples[name, m] for m in names}
        results[name] = {
            "operation": op, "input_sha256": sha(path), "input_bytes": path.stat().st_size,
            "timing_ns": {m: {"median": statistics.median(v), "p95": percentile(v, .95)} for m, v in values.items()},
            "speedup": {m: paired(values["original"], values[m]) for m in names[1:]},
        }
    return results, write(args.output / "samples.ndjson.gz", "".join(json.dumps(row) + "\n" for row in rows))


def run(args, repo, directory, server, cpu_model):
    is_darwin = platform.system() == "Darwin"
    candidate = "pmull" if is_darwin else "pclmul"
    call_field = f"observed_{candidate}_calls"
    vort = directory / "vort"
    vort.mkdir()
    tar = directory / "vort.tar"
    command(["git", "archive", "--format=tar", f"--output={tar}", VORT, "src", *GZIP_INPUTS["validation"]], args.vort)
    command(["tar", "-xf", tar], vort)
    tar.unlink()
    archive = directory / "zev.tar.gz"
    revision = command(["git", "rev-parse", "--verify", f"{args.zev_commit}^{{commit}}"], repo).strip()
    command(["git", "archive", "--format=tar.gz", "--prefix=zev/", f"--output={archive}", revision], repo)
    url = f"http://127.0.0.1:{server.server_port}/{archive.name}"
    (vort / "build.zig.zon").write_text('.{ .name = .vort, .version = "0.0.1", .fingerprint = 0x66fa02100d719e20, '
                                      '.minimum_zig_version = "0.16.0", .dependencies = .{}, .paths = .{ "" } }\n')
    for name, dest in [("build.zig", "build.zig"), ("driver.zig", "zev_driver.zig"), ("kernels.zig", "zev_kernels.zig")]:
        shutil.copyfile(repo / "bench/vort_integration" / name, vort / dest)
    package = command([args.zig, "fetch", "--global-cache-dir", str(directory / "global"), url], vort).strip()
    if not re.fullmatch(r"zev-[A-Za-z0-9_.-]+", package) or not (vort / "zig-pkg" / package / "src/root.zig").is_file():
        raise RuntimeError("Zev did not resolve inside the isolated package cache")
    replace_once(vort / "build.zig.zon", ".dependencies = .{}", ".dependencies = .{ .zev = .{ .url = " +
                 json.dumps(url) + ", .hash = " + json.dumps(package) + " } }")
    checksum = vort / CHECKSUM
    original_source = sha(checksum)
    executables, builds = {}, {}
    executables["original"], builds["original"] = build(args, (directory, vort), cpu_model, "original", "original")
    cases = fixtures(vort, directory, executables["original"])
    apply_hooks(checksum)
    hooked_source = sha(checksum)
    for label, backend in ((candidate, candidate), ("observed", candidate), ("withdrawn", "original")):
        executables[label], builds[label] = build(args, (directory, vort), cpu_model, label, backend, observe=label == "observed")
        if builds[label]["checksum_source_sha256"] != hooked_source:
            raise RuntimeError("changing the backend changed the patched Vort source")
    verification = {}
    for name, (op, path, expected_calls, expected_hash) in cases.items():
        if op == "vhdx_read":  # Both VHDX benchmark paths use this same image.
            continue
        reports = {}
        for label, exe in executables.items():
            result = json.loads(command([exe, "verify", op, path], vort))
            if result.pop("calls") != (expected_calls if label == "observed" else 0):
                raise RuntimeError(f"{label} {name}: unexpected {candidate.upper()} entry count")
            if expected_hash and result["sha256"] != expected_hash:
                raise RuntimeError(f"{label} {name}: wrong gzip source digest")
            reports[label] = result
        if any(result != reports["original"] for result in reports.values()):
            raise RuntimeError(f"{name}: decoded content, metadata or errors changed")
        verification[name] = {**reports["original"], call_field: expected_calls}
    print("Measure decoded formats", flush=True)
    timings, samples = measure(args, cases, executables, candidate, directory)
    report = {
        "schema": "zev.vort-format-integration/1", "zev_commit": revision, "vort_commit": VORT,
        "zev_archive_sha256": sha(archive), "zev_package_hash": package,
        "zig": command([args.zig, "version"], repo).strip(), "host": platform.platform(),
        "cpu": cpu_brand(repo), "target_cpu": cpu_model,
        "original_checksum_source_sha256": original_source, "hooked_checksum_source_sha256": hooked_source,
        "builds": builds, "verification": verification, "rounds": args.rounds, "results": timings, "samples": samples,
    }
    (args.output / "summary.json").write_text(json.dumps(report, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--vort", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--zev-commit", default="HEAD")
    parser.add_argument("--audit-python", default="python3")
    parser.add_argument("--objdump")
    parser.add_argument("--cpu")
    parser.add_argument("--rounds", type=int, default=18)
    args = parser.parse_args()
    system, machine = platform.system(), platform.machine()
    if (system, machine) not in {("Darwin", "arm64"), ("Linux", "x86_64")}:
        parser.error("this static deployment comparison requires macOS AArch64 or Linux x86-64")
    if args.rounds < 6 or args.rounds % 6:
        parser.error("use a positive multiple of six rounds for balanced ordering")
    repo = Path(__file__).resolve().parents[1]
    args.vort, args.output = args.vort.resolve(), args.output.resolve()
    flags = linux_cpu_flags() if system == "Linux" else set()
    cpu_model = args.cpu or default_cpu(system, flags)
    if system == "Darwin":
        for feature in ("AES", "PMULL", "CRC32"):
            if command(["sysctl", "-n", f"hw.optional.arm.FEAT_{feature}"], repo).strip() != "1":
                parser.error(f"the host must report ARM {feature}")
    else:
        missing = sorted(required_linux_flags(cpu_model) - flags)
        if missing:
            parser.error(f"the host must report x86 {', '.join(missing)}")
    args.output.mkdir(parents=True, exist_ok=False)
    with tempfile.TemporaryDirectory(prefix="zev-vort-e2e-") as temp:
        directory = Path(temp).resolve()
        with ThreadingHTTPServer(("127.0.0.1", 0), partial(QuietHandler, directory=directory)) as server:
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            try:
                run(args, repo, directory, server, cpu_model)
            finally:
                server.shutdown()
                server.server_close()
                worker.join()


if __name__ == "__main__":
    main()
