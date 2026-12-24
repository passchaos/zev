"""Snapshot and compare ordinary Zev against strengthened real-library adapters."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import io
from report import summarize


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--foreign", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True)
    p.add_argument("--zig", default="zig")
    p.add_argument("--baseline", default="357c60c")
    p.add_argument("--candidate-revision", default="WORKTREE")
    p.add_argument("--cpus", default="6,8")
    p.add_argument("--processes", type=int, default=3)
    p.add_argument("--rounds", type=int, default=20)
    p.add_argument("--duration-ns", type=int, default=1_000_000)
    p.add_argument("--cases", default="0:1:32,1:1:32,1:3:32,7:1:32,7:3:32,8:3:32,9:1:32,9:3:32,17:7:64,32:1:32,33:17:128,128:32:1024,129:32:1024,768:32:1024,1024:64:1024,4096:1:128,4096:24:256,8192:512:4096")
    p.add_argument("--offsets", default="0,1")
    p.add_argument("--build-only", action="store_true")
    p.add_argument("--frozen-corpus", type=Path, help="Existing verified Hetu training/validation corpus")
    p.add_argument("--frozen-only", action="store_true")
    a = p.parse_args()
    if a.processes <= 0 or not 0 < a.rounds <= 1000 or not 0 < a.duration_ns <= 1_000_000_000:
        p.error("invalid process/round/duration")
    if a.frozen_only and not a.frozen_corpus:
        p.error("--frozen-only requires --frozen-corpus")
    try:
        cases = [] if a.frozen_only else [tuple(map(int, x.split(":"))) for x in a.cases.split(",")]
        offsets = list(map(int, a.offsets.split(",")))
        cpus = list(map(int, a.cpus.split(",")))
        if any(len(c) != 3 or c[0] < 0 or c[0] > 1 << 20 or c[1] < 0 or c[1] > 1 << 20 or not 0 < c[2] <= 1 << 20 or c[0] * c[2] > 1 << 27 for c in cases):
            raise ValueError("invalid case")
        if len(set(cases)) != len(cases) or len(set(cpus)) != len(cpus) or len(set(offsets)) != len(offsets) or any(x < 0 for x in cpus) or any(not 0 <= x <= 31 for x in offsets):
            raise ValueError("invalid/duplicate CPU, case or offset")
    except ValueError as err:
        p.error(str(err))
    root = Path(__file__).resolve().parent
    repo = root.parents[2]
    out = a.output.resolve()
    if out.exists():
        p.error("use a new output directory to preserve all evidence")
    out.mkdir(parents=True)
    records = []

    def command(argv, capture=True):
        r = subprocess.run([str(x) for x in argv], text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        records.append(dict(argv=[str(x) for x in argv], exit_code=r.returncode, stderr=r.stderr))
        (out / "commands.json").write_text(json.dumps(records, indent=2) + "\n")
        if r.returncode:
            raise RuntimeError(r.stderr)
        return r.stdout

    sources = {}
    for label, revision in [("old", a.baseline), ("next", a.candidate_revision)]:
        directory = out / label
        directory.mkdir()
        if revision == "WORKTREE":
            for name in ("src", "bench/workloads"):
                shutil.copytree(repo / name, directory / name)
        else:
            archive = subprocess.check_output(["git", "-C", str(repo), "archive", revision, "src", "bench/workloads"])
            with tarfile.open(fileobj=io.BytesIO(archive)) as t:
                t.extractall(directory, filter="data")
        options = directory / "label.zig"
        options.write_text('pub const prefix = "' + label + '";\n')
        flags = ["-OReleaseFast", "-mcpu=native"]
        command([a.zig, "build-obj", "-fllvm", *flags, "--dep", "lexical", "--dep", "label", "-Mroot=" + str(root / "bridge.zig"),
                 *flags, "--dep", "zev", "-Mlexical=" + str(directory / "bench/workloads/lexical.zig"),
                 *flags, "-Mzev=" + str(directory / "src/root.zig"),
                 *flags, "-Mlabel=" + str(options), "-femit-bin=" + str(out / (label + ".o"))])
        sources[label] = {str(path.relative_to(directory)): hashlib.sha256(path.read_bytes()).hexdigest()
                          for path in sorted(directory.rglob("*.zig"))}
    foreign = a.foreign.resolve()
    libraries = [foreign / "highway.a", foreign / "rust/target/release/libzev_lexical_strong_comparison.a"]
    command([a.zig, "test", root / "verify.zig", "-OReleaseSafe", "-fllvm", *libraries, "-lc", "-lc++"])
    command([a.zig, "build-exe", root / "main.zig", "-OReleaseFast", "-mcpu=native", "-fllvm",
             out / "old.o", out / "next.o", *libraries, "-lc", "-lc++", "-femit-bin=" + str(out / "comparison")])
    identity = {"baseline": a.baseline, "candidate": a.candidate_revision, "source_files": sources,
                "artifact_sha256": hashlib.sha256((out / "comparison").read_bytes()).hexdigest(),
                "foreign_identity": json.loads((foreign / "identity.json").read_text()),
                "zig_version": command([a.zig, "version"]).strip(),
                "environment": {"uname": command(["uname", "-a"]).strip(), "cpu": command(["lscpu"]).strip()},
                "driver_files": {str(path.relative_to(root)): hashlib.sha256(path.read_bytes()).hexdigest()
                                 for path in sorted(root.iterdir()) if path.suffix in {".zig", ".py", ".cc", ".rs"}},
                "scope": "host-only native object calls, synthetic/frozen BF16 data, not runtime Plan or end-to-end"}
    banks = {}
    if a.frozen_corpus:
        from comparison.lexical_replay import corpus
        banks = corpus(a.frozen_corpus)
        for split, (data, meta, spans) in banks.items():
            (out / (split + ".bank")).write_bytes(data)
        identity["frozen_banks"] = {split: meta for split, (_, meta, _) in banks.items()}
    (out / "identity.json").write_text(json.dumps(identity, indent=2) + "\n")
    config = {"rounds": a.rounds, "samples": []}
    results = []
    if not a.build_only:
        for cpu in cpus:
            for case in cases:
                for offset in offsets:
                    for process in range(a.processes):
                        name = "-".join(map(str, (cpu, *case, offset, process))) + ".ndjson"
                        data = command(["taskset", "-c", cpu, out / "comparison", *case, a.rounds, a.duration_ns, offset])
                        (out / name).write_text(data)
                        item = dict(cpu=cpu, case=[*case, offset], process=process, file=name)
                        config["samples"].append(item)
                        report = summarize([json.loads(line) for line in data.splitlines()], item["case"], a.rounds)
                        report.update(cpu=cpu, process=process)
                        results.append(report)
                        print(name, {k: round(v["median_speedup"], 3) for k, v in report["paired"].items()}, flush=True)
                        (out / "config.json").write_text(json.dumps(config, indent=2) + "\n")
                        (out / "summary.json").write_text(json.dumps({"complete": False, "results": results}, indent=2) + "\n")
            for split, (_, meta, _) in banks.items():
                case = [meta["width"], meta["tokens"], meta["rows"], 4680]
                for process in range(a.processes):
                    name = f"trace-{split}-cpu{cpu}-process{process}.ndjson"
                    data = command(["taskset", "-c", cpu, out / "comparison", "trace", out / (split + ".bank"), a.rounds, a.duration_ns])
                    (out / name).write_text(data)
                    item = dict(cpu=cpu, case=case, process=process, file=name, split=split)
                    config["samples"].append(item)
                    report = summarize([json.loads(line) for line in data.splitlines()], case, a.rounds)
                    report.update(cpu=cpu, process=process, split=split)
                    results.append(report)
                    print(name, {k: round(v["median_speedup"], 3) for k, v in report["paired"].items()}, flush=True)
                    (out / "config.json").write_text(json.dumps(config, indent=2) + "\n")
                    (out / "summary.json").write_text(json.dumps({"complete": False, "results": results}, indent=2) + "\n")
    (out / "config.json").write_text(json.dumps(config, indent=2) + "\n")
    (out / "summary.json").write_text(json.dumps({"complete": not a.build_only, "results": results}, indent=2) + "\n")
    print(out)


if __name__ == "__main__":
    main()
