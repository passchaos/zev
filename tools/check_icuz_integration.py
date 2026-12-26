"""Verify and time ICUZ's public collation calls with switchable static counting."""

import argparse
from collections import defaultdict
from functools import partial
import hashlib
from http.server import ThreadingHTTPServer
import json
from pathlib import Path
import platform
import re
import shutil
import statistics
import subprocess
import tempfile
import threading
import time

from check_archive_package import QuietHandler, command
from comparison.archive import write
from comparison.build import sha, text_size
from comparison.stats import paired, percentile


ICUZ = "427c1f26f9ba68c0dd50fe7d7ba5d1409c3deb60"
REGEXZ = "7c5180ccada9ab03af82fecf55303aeb39bff734"
COUNT_SIGNATURE = "pub fn countCodepoints(text: []const u8) usize {\n"
COUNT_HOOK = (
    '    if (@import("build_options").use_zev_count)\n'
    '        return @import("zev_count").direct.countCodepoints(text);\n'
)


def snapshot(repo, revision, dest):
    archive = dest.with_suffix(".tar")
    command(["git", "archive", "--format=tar", f"--output={archive}", revision], repo)
    dest.mkdir()
    command(["tar", "-xf", str(archive)], dest)
    archive.unlink()


def replace_once(path, text, replacement):
    source = path.read_text()
    if source.count(text) != 1:
        raise RuntimeError(f"expected one integration point in {path.name}")
    path.write_text(source.replace(text, replacement))


def cpu_brand(repo):
    if platform.system() == "Darwin":
        return command(["sysctl", "-n", "machdep.cpu.brand_string"], repo).strip()
    for line in Path("/proc/cpuinfo").read_text().splitlines():
        if line.startswith("model name"):
            return line.split(":", 1)[1].strip()
    return platform.processor() or platform.machine()


def verify(executable, expected, observe):
    result = subprocess.run([executable, "verify"], capture_output=True, timeout=60)
    if result.returncode != 0:
        raise RuntimeError(f"{executable.parent.parent.name} verification exited {result.returncode}: "
                           + result.stderr.decode(errors="replace"))
    fields = dict(re.findall(r"(\w+)=(\d+)", result.stderr.decode()))
    fields = {name: int(value) for name, value in fields.items()}
    if expected is not None and result.stdout != expected:
        raise RuntimeError("sort keys or element weights differ from original ICUZ")
    if fields != {
        "count_inputs": 9989, "guard_inputs": 1543, "invalid_inputs": 14,
        "valid_inputs": 112, "sort_count_calls": 64, "element_count_calls": 112,
        "observed": 10186 if observe else 0,
    }:
        raise RuntimeError(f"unexpected verification totals: {fields}")
    fields.update({"output_bytes": len(result.stdout), "output_sha256": hashlib.sha256(result.stdout).hexdigest()})
    return fields, result.stdout


def measure(executables, rounds, output):
    modes = tuple(executables)
    rows = []
    by_case = defaultdict(lambda: defaultdict(list))
    expected = {}
    for round_index in range(rounds):
        order = modes if round_index % 2 == 0 else modes[::-1]
        offset = (round_index // 2) % len(modes)
        for position, mode in enumerate(order[offset:] + order[:offset]):
            samples = [json.loads(line) for line in command([executables[mode], "measure"], output).splitlines()]
            if len(samples) != 21 or len({(s["case"], s["op"]) for s in samples}) != 21:
                raise RuntimeError("incomplete collation sample")
            for s in samples:
                key = s["case"], s["op"]
                identity = s["length"], s["iterations"], s["result"]
                if expected.setdefault(key, identity) != identity or min(s["ns"], s["iterations"]) <= 0:
                    raise RuntimeError(f"invalid benchmark result: {s}")
                by_case[key][mode].append(s["ns"] / s["iterations"])
                rows.append(dict(s, round=round_index, position=position, backend=mode))
    summary = []
    for (case, op), timings in by_case.items():
        if any(len(timings[mode]) != rounds for mode in modes):
            raise RuntimeError("incomplete paired collation sample")
        summary.append({
            "case": case, "op": op, "length": expected[case, op][0],
            "timing_ns": {mode: {"median": statistics.median(values), "p95": percentile(values, 0.95)}
                          for mode, values in timings.items()},
            "speedup_vs_original": {mode: paired(timings["original"], timings[mode]) for mode in modes[1:]},
        })
    return summary, write(output / "samples.ndjson.gz", "".join(json.dumps(row) + "\n" for row in rows))


def run(args, repo, directory, server):
    is_darwin = platform.system() == "Darwin"
    cpu_model = args.cpu or ("baseline" if is_darwin else "x86_64_v3")
    icuz = directory / "icuz"
    snapshot(args.icuz, ICUZ, icuz)
    snapshot(args.regexz, REGEXZ, directory / "regexz")
    cache = directory / "global-cache"
    local = directory / "local-cache"
    archive = directory / "zev.tar.gz"
    revision = command(["git", "rev-parse", f"{args.zev_commit}^{{commit}}"], repo).strip()
    command(["git", "archive", "--format=tar.gz", "--prefix=zev/", f"--output={archive}", revision], repo)
    url = f"http://127.0.0.1:{server.server_port}/{archive.name}"
    package = command([args.zig, "fetch", "--global-cache-dir", str(cache), url], icuz).strip()
    if not re.fullmatch(r"[A-Za-z0-9_.-]+", package) or not (icuz / "zig-pkg" / package / "src/root.zig").is_file():
        raise RuntimeError("Zev did not resolve inside ICUZ's isolated package cache")
    replace_once(icuz / "build.zig.zon", "    .dependencies = .{\n",
                 f"    .dependencies = .{{\n        .zev = .{{ .url = {json.dumps(url)}, .hash = {json.dumps(package)} }},\n")
    for name, dest in [("build.zig", "build.zig"), ("driver.zig", "zev_driver.zig"), ("kernels.zig", "zev_kernels.zig")]:
        shutil.copyfile(repo / "bench/icuz" / name, icuz / dest)
    scalar = icuz / "src/unicode/scalar/root.zig"
    original_scalar = sha(scalar)
    builds = {}

    def build(label, backend, observe=False):
        prefix = directory / label
        optimize = "ReleaseSafe" if observe else "ReleaseFast"
        argv = [args.zig, "build", "install", f"-Dbackend={backend}", f"-Doptimize={optimize}",
                f"-Dcpu={cpu_model}", "-j1", "--prefix", str(prefix), "--global-cache-dir", str(cache),
                "--cache-dir", str(local), "--summary", "all"]
        if backend != "fixed32" and not observe:
            argv += ["audit", f"-Daudit-python={args.audit_python}"]
            if args.objdump:
                argv += [f"-Daudit-objdump={args.objdump}"]
        if observe:
            argv.append("-Dobserve=true")
        print(f"Build and check {label}", flush=True)
        start = time.monotonic()
        build_log = command(argv, icuz)
        elapsed = time.monotonic() - start
        exe = prefix / "bin/icuz-count"
        identity = sha(exe)
        record = {"backend": backend, "argv": argv, "seconds": elapsed, "exe_sha256": identity,
                  "text_bytes": text_size(exe, args.objdump), "scalar_sha256": sha(scalar), "build_log": build_log}
        if backend != "fixed32" and not observe:
            for path in local.rglob("instruction_audit.json"):
                report = json.loads(path.read_text())
                if report.get("artifact_sha256") == identity and report["status"] == "passed":
                    dest = args.output / f"isa-{label}.json"
                    shutil.copyfile(path, dest)
                    record["isa_audit"] = dest.name
                    break
            else:
                raise RuntimeError(f"no successful final ISA audit for {label}")
        builds[label] = record
        return exe

    original = build("original", "fixed32")
    builds["original"]["verification"], expected = verify(original, None, False)
    replace_once(scalar, COUNT_SIGNATURE, COUNT_SIGNATURE + COUNT_HOOK)
    hooked_scalar = sha(scalar)
    timings = {"original": original}
    backends = ("portable", "neon") if is_darwin else ("portable",)
    for backend in backends:
        label = backend + "-observed"
        builds_observed = build(label, backend, observe=True)
        builds[label]["verification"], _ = verify(builds_observed, expected, True)
        exe = build(backend, backend)
        builds[backend]["verification"], _ = verify(exe, expected, False)
        timings[backend] = exe
    withdrawn = build("withdrawn", "fixed32")
    builds["withdrawn"]["verification"], _ = verify(withdrawn, expected, False)
    if not is_darwin:
        timings["withdrawn"] = withdrawn
    if any(builds[name]["scalar_sha256"] != hooked_scalar for name in builds if name != "original"):
        raise RuntimeError("changing the backend changed ICUZ's patched source")
    print("Start paired measurements after completing compilation", flush=True)
    summary, samples = measure(timings, args.rounds, args.output)
    report = {
        "schema": "zev.icuz-integration/1", "icuz_commit": ICUZ, "regexz_commit": REGEXZ,
        "zev_commit": revision, "zev_archive_sha256": sha(archive), "zev_package_hash": package,
        "host": platform.platform(), "cpu": cpu_brand(repo), "target_cpu": cpu_model,
        "zig": command([args.zig, "version"], repo).strip(),
        "original_scalar_sha256": original_scalar, "hooked_scalar_sha256": hooked_scalar,
        "builds": builds, "rounds": args.rounds, "samples": samples, "results": summary,
    }
    (args.output / "summary.json").write_text(json.dumps(report, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--icuz", type=Path, required=True)
    parser.add_argument("--regexz", type=Path, required=True)
    parser.add_argument("--zev-commit", default="015433e" if platform.system() == "Darwin" else "HEAD")
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--audit-python", default="python3")
    parser.add_argument("--objdump")
    parser.add_argument("--cpu")
    parser.add_argument("--rounds", type=int, default=18 if platform.system() == "Darwin" else 24)
    args = parser.parse_args()
    if (platform.system(), platform.machine()) not in {("Darwin", "arm64"), ("Linux", "x86_64")}:
        parser.error("this benchmark requires arm64 macOS or x86_64 Linux")
    if args.rounds < 6 or args.rounds % 6:
        parser.error("use a positive multiple of six rounds for balanced ordering")
    for key in ("icuz", "regexz", "output"):
        setattr(args, key, getattr(args, key).resolve())
    args.output.mkdir(parents=True, exist_ok=False)
    repo = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory(prefix="zev-icuz-") as temp:
        directory = Path(temp).resolve()
        with ThreadingHTTPServer(("127.0.0.1", 0), partial(QuietHandler, directory=str(directory))) as server:
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            try:
                run(args, repo, directory, server)
            finally:
                server.shutdown()
                server.server_close()
                worker.join()


if __name__ == "__main__":
    main()
