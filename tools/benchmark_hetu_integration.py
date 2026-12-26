"""Verify and time the original Hetu CPU lexical entry on whole prepared requests."""
import argparse
from collections import defaultdict
from functools import partial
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
from check_icuz_integration import replace_once
from comparison.archive import write
from comparison.build import sha, text_size
from comparison.lexical_replay import corpus
from comparison.stats import paired, percentile
from freeze_hetu_lexical import HETU, ORACLE, REQUESTS, sha as digest_bytes


LEXICAL = Path("src/runtime/decision/clef/lexical.zig")
HOOK = "        const count: f64 = @floatFromInt(ids.len);\n"
INSERT = (
    '        if (@import("integration_options").use_zev and width != 0 and\n'
    '            @import("builtin").cpu.arch.endian() == .little and @intFromPtr(bytes.ptr) % @alignOf(u16) == 0)\n'
    '        {\n'
    '            const words = std.mem.bytesAsSlice(u16, @as([]align(@alignOf(u16)) const u8, @alignCast(bytes)));\n'
    '            const destination = output[option * width ..][0..width];\n'
    '            if (@import("zev_lexical").direct.fixed8(words, ids, width, destination) == width) continue;\n'
    '        }\n'
)
WRAPPER = '''
pub const lexical = @import("src/runtime/decision/clef/lexical.zig");
pub const preparation = @import("src/runtime/decision/clef/preparation.zig");
pub const safetensors = @import("src/formats/safetensors.zig");
'''


def prepare_inputs(repo, hetu, directory):
    bank_root = repo / "docs/evidence/hetu_lexical_corpus"
    banks = corpus(bank_root)
    oracle_path = hetu / ORACLE
    oracle = json.loads(oracle_path.read_text())
    recorded = {case["request"]["id"]: case for case in oracle["cases"]}
    inputs = {}
    for split, names in REQUESTS.items():
        data, metadata, _ = banks[split]
        manifest = json.loads((bank_root / f"{split}.json").read_text())
        if sha(oracle_path) != manifest["prepare_oracle_sha256"]:
            raise RuntimeError("prepared oracle differs from the frozen lexical corpus")
        requests, offset = [], 0
        for name in names:
            case = recorded[name]
            spans = [span for question in case["questions"] for span in question["option_spans"]]
            token_slices = [case["input_ids"][span["start"]:span["end"]] for span in spans]
            for index, tokens in enumerate(token_slices):
                frozen = manifest["calls"][offset]
                if (frozen["request"], frozen["option"], frozen["tokens"]) != (name, index, tokens):
                    raise RuntimeError("request span differs from frozen span")
                offset += 1
            requests.append({"id": name, "input_ids": case["input_ids"], "option_spans": spans})
        if offset != len(manifest["calls"]):
            raise RuntimeError("missing options in prepared requests")
        bank = directory / f"{split}.bin"
        bank.write_bytes(data)
        records = directory / f"{split}.json"
        records.write_text(json.dumps(requests))
        inputs[split] = (bank, records, {
            **metadata, "records_sha256": sha(records),
            "requests": {r["id"]: len(r["option_spans"]) for r in requests},
        })
    return inputs


def build(args, directory, hetu, label, enabled=False, observed=False):
    print("Build Hetu", label, flush=True)
    prefix = directory / label
    optimize = "ReleaseSafe" if observed else "ReleaseFast"
    cpu_flag = "-Dcpu=baseline" if platform.system() == "Darwin" else "-Dcpu=x86_64_v3"
    argv = [args.zig, "build", "install", "test-lexical", "-j1", "--summary", "all",
            f"-Doptimize={optimize}", cpu_flag, "--prefix", prefix,
            "--global-cache-dir", directory / "global", "--cache-dir", directory / "cache"]
    if enabled:
        argv.append("-Duse-zev=true")
    if observed:
        argv.append("-Dobserve=true")
    if label == "zev":
        argv += ["audit", f"-Daudit-python={args.audit_python}"]
        if args.objdump:
            argv.append(f"-Daudit-objdump={args.objdump}")
    started = time.monotonic()
    log = command(list(map(str, argv)), hetu)
    path = prefix / "bin/hetu-lexical"
    record = {"argv": list(map(str, argv)), "seconds": time.monotonic() - started,
              "artifact_sha256": sha(path), "lexical_sha256": sha(hetu / LEXICAL),
              "text_bytes": text_size(path), "log": log}
    if label == "zev":
        for audit in (directory / "cache").rglob("instruction_audit.json"):
            result = json.loads(audit.read_text())
            if result["status"] == "passed" and result["artifact_sha256"] == record["artifact_sha256"]:
                record["isa"] = result
                break
        else:
            raise RuntimeError("no passing ISA report for the measured Hetu executable")
    return path, record


def execute(executable, parts, iterations, directory, observe=False):
    bank, records, metadata = parts
    lines = command([executable, bank, records, str(iterations)], directory).splitlines()
    output = list(map(json.loads, lines))
    if [r["id"] for r in output] != list(metadata["requests"]):
        raise RuntimeError("unexpected prepared request/order")
    for row in output:
        count = metadata["requests"][row["id"]]
        expected = (iterations, count, count * metadata["width"], count if observe else 0)
        if (row["iterations"], row["options"], row["checked_elements"], row["calls"]) != expected or row["elapsed_ns"] <= 0:
            raise RuntimeError(f"unexpected lexical verification: {row}")
    return output


def measure(args, directory, inputs, executables):
    modes = ("original", "zev", "withdrawn")
    raw, by_request = [], defaultdict(lambda: defaultdict(list))
    for round_no in range(args.rounds):
        order = modes if round_no % 2 == 0 else modes[::-1]
        rotate = round_no // 2 % len(modes)
        splits = tuple(inputs) if round_no % 2 == 0 else tuple(reversed(inputs))
        for split in splits:
            for mode in order[rotate:] + order[:rotate]:
                for sample in execute(executables[mode], inputs[split], 128, directory):
                    raw.append(dict(sample, mode=mode, split=split, round=round_no))
                    by_request[sample["id"]][mode].append(sample["elapsed_ns"] / sample["iterations"])
    results = {}
    for name, readings in by_request.items():
        results[name] = {
            "timing_ns": {m: {"median": statistics.median(v), "p95": percentile(v, .95)} for m, v in readings.items()},
            "speedup": {m: paired(readings["original"], readings[m]) for m in modes[1:]},
        }
    return results, write(args.output / "samples.ndjson.gz", "".join(json.dumps(row) + "\n" for row in raw))


def cpu_brand(repo):
    if platform.system() == "Darwin":
        return command(["sysctl", "-n", "machdep.cpu.brand_string"], repo).strip()
    for line in Path("/proc/cpuinfo").read_text().splitlines():
        if line.startswith("model name"):
            return line.split(":", 1)[1].strip()
    return platform.processor() or platform.machine()


def run(args, repo, directory, port):
    hetu = directory / "hetu"
    hetu.mkdir()
    tar_path = directory / "hetu.tar"
    command(["git", "archive", "--format=tar", f"--output={tar_path}", HETU, "src"], args.hetu)
    command(["tar", "-xf", tar_path], hetu)
    tar_path.unlink()
    inputs = prepare_inputs(repo, hetu, directory)
    revision = command(["git", "rev-parse", "--verify", f"{args.zev_commit}^{{commit}}"], repo).strip()
    archive = directory / "zev.tar.gz"
    command(["git", "archive", "--format=tar.gz", "--prefix=zev/", f"--output={archive}", revision], repo)
    url = f"http://127.0.0.1:{port}/{archive.name}"
    for name, target in (("build", "build"), ("driver", "zev_driver"), ("kernels", "zev_kernels")):
        shutil.copyfile(repo / "bench/hetu_integration" / f"{name}.zig", hetu / f"{target}.zig")
    shutil.copyfile(repo / "bench/comparison/lexical_bank.zig", hetu / "lexical_bank.zig")
    (hetu / "hetu.zig").write_text(WRAPPER)
    zon = hetu / "build.zig.zon"
    zon.write_text('.{ .name = .kernel_consumer, .version = "0.0.0", .fingerprint = 0x0a66cf0a904649a3, '
                   '.minimum_zig_version = "0.16.0", .dependencies = .{}, .paths = .{ "" } }\n')
    package = command([args.zig, "fetch", "--global-cache-dir", str(directory / "global"), url], hetu).strip()
    if not re.fullmatch(r"zev-[A-Za-z0-9_.-]+", package) or not (hetu / "zig-pkg" / package / "src/root.zig").is_file():
        raise RuntimeError("Zev did not resolve in the isolated fetch cache")
    replace_once(zon, ".dependencies = .{}", ".dependencies = .{ .zev = .{ .url = " + json.dumps(url) +
                 ", .hash = " + json.dumps(package) + " } }")
    paths, builds = {}, {}
    paths["original"], builds["original"] = build(args, directory, hetu, "original")
    replace_once(hetu / LEXICAL, HOOK, INSERT + HOOK)
    patched_sha = sha(hetu / LEXICAL)
    for label in ("zev", "observed", "withdrawn"):
        paths[label], builds[label] = build(args, directory, hetu, label, label != "withdrawn", label == "observed")
        if builds[label]["lexical_sha256"] != patched_sha:
            raise RuntimeError("build selection changed Hetu's lexical source")
    verification = {label: {split: execute(path, parts, 1, directory, observe=label == "observed")
                            for split, parts in inputs.items()} for label, path in paths.items()}
    print("Measure the original production lexical entry", flush=True)
    results, samples = measure(args, directory, inputs, paths)
    report = {
        "schema": "zev.hetu-lexical-integration/1", "zev_commit": revision, "hetu_commit": HETU,
        "zev_package_hash": package, "zev_archive_sha256": sha(archive),
        "host": platform.platform(), "cpu": cpu_brand(repo),
        "zig": command([args.zig, "version"], repo).strip(), "inputs": {k: v[2] for k, v in inputs.items()},
        "hook_sha256": digest_bytes(INSERT.encode()), "builds": builds,
        "rounds": args.rounds, "verification": verification, "results": results, "samples": samples,
    }
    (args.output / "summary.json").write_text(json.dumps(report, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--hetu", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--zev-commit", default="HEAD")
    parser.add_argument("--audit-python", default="python3")
    parser.add_argument("--objdump")
    parser.add_argument("--rounds", type=int, default=24)
    args = parser.parse_args()
    if (platform.system(), platform.machine()) not in {("Darwin", "arm64"), ("Linux", "x86_64")}:
        parser.error("this comparison requires macOS AArch64 or Linux x86_64")
    if args.rounds < 6 or args.rounds % 6:
        parser.error("use a positive multiple of six rounds")
    args.hetu, args.output = args.hetu.resolve(), args.output.resolve()
    args.output.mkdir(parents=True, exist_ok=False)
    repo = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory(prefix="zev-hetu-request-") as temp:
        directory = Path(temp).resolve()
        with ThreadingHTTPServer(("127.0.0.1", 0), partial(QuietHandler, directory=directory)) as server:
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            try:
                run(args, repo, directory, server.server_port)
            finally:
                server.shutdown()
                worker.join()


if __name__ == "__main__":
    main()
