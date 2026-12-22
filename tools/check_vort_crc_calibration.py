"""Recalculate the Vort CRC admission decision from frozen inputs and samples."""
import argparse
import gzip
import json
from pathlib import Path
import tarfile

from comparison.crc_trace import CRITICAL, CRITICAL_RUNS, POLYNOMIALS, RUNS, THRESHOLDS, corpus, decide, sample_stats
from freeze_vort_crc import VORT, sha


def check(directory, corpus_dir):
    summary = json.loads((directory / "summary.json").read_text())
    environment = json.loads((directory / "environment.json").read_text())
    if (summary["schema"] != "zev.vort-crc-calibration/1" or summary["default_library_policy_changed"] or
            environment["vort"] != VORT or environment["zig"] != "0.16.0"):
        raise ValueError("CRC calibration provenance does not match the frozen trial")
    builds = environment["builds"]
    if ([row["threshold"] for row in builds] != list(THRESHOLDS) or
            any(row["vort"]["commit"] != VORT or row["isa_audit"] != "isolated Zev direct/auto consumers passed" or
                any(cmd["exit_code"] != 0 for cmd in row["commands"]) for row in builds)):
        raise ValueError("missing CRC build, Vort source, or ISA evidence")
    if set(summary["results"]) != set(POLYNOMIALS):
        raise ValueError("missing CRC polynomial")
    for build in builds:
        if set(build["consumer_audits"]) != {"direct", "auto"}:
            raise ValueError("missing isolated CRC consumer ISA audit")
        for mode, audit in build["consumer_audits"].items():
            if audit["status"] != "passed" or audit["build_id"] not in build["sizes"][f"{mode}_execution"]:
                raise ValueError("CRC consumer execution and its ISA audit differ")
    inputs = corpus(corpus_dir)
    receipt = summary["sample_archive"]
    archive = directory / receipt["file"]
    if sha(archive.read_bytes()) != receipt["sha256"]:
        raise ValueError("CRC sample archive digest differs")
    with tarfile.open(archive, "r:gz") as packed:
        members = packed.getmembers()
        available = {member.name: member for member in members if member.isfile()}
        if len(available) != len(members) or len(members) != receipt["members"]:
            raise ValueError("invalid CRC archive membership")

        def verify(row, polynomial, threshold, label, bank=None, length=None):
            filename = label + ".ndjson.gz"
            if row["file"] != filename or threshold != row["threshold"]:
                raise ValueError("incorrect CRC sample position")
            compressed = packed.extractfile(available.pop(filename)).read()
            raw = gzip.decompress(compressed)
            if sha(compressed) != row["archive_sha256"] or sha(raw) != row["raw_sha256"]:
                raise ValueError("CRC sample digest differs")
            checked = sample_stats(raw.decode(), polynomial, threshold, bank, length)
            if checked != row["result"]:
                raise ValueError("recomputed CRC statistics differ")
            return checked["metadata"]

        for polynomial, measurements in summary["results"].items():
            training, validation, critical = (measurements[name] for name in ("training", "validation", "critical"))
            if len(training) != len(THRESHOLDS) or len(validation) != RUNS or len(critical) != len(CRITICAL) * CRITICAL_RUNS:
                raise ValueError("incomplete CRC replay matrix")
            build_ids = {}
            for cut, row in zip(THRESHOLDS, training):
                info = verify(row, polynomial, cut, f"{polynomial}-train-{cut}", bank=inputs["training", polynomial][1])
                build_ids[cut] = (info["build_id"], info["object_ids"])
                if info["object_ids"] != build_ids[None][1]:
                    raise ValueError("CRC calibration changed inner kernel objects or safety settings")
            decision = decide(training, validation, critical)
            if decision != measurements["decision"]:
                raise ValueError("CRC policy decision differs")
            cut = decision["threshold"]
            for run, row in enumerate(validation):
                info = verify(row, polynomial, cut, f"{polynomial}-validation-{run}", bank=inputs["validation", polynomial][1])
                if (info["build_id"], info["object_ids"]) != build_ids[cut]:
                    raise ValueError("CRC validation used a different Plan build")
            for index, row in enumerate(critical):
                length, run = CRITICAL[index // CRITICAL_RUNS], index % CRITICAL_RUNS
                info = verify(row, polynomial, cut, f"{polynomial}-critical-{length}-{run}", length=length)
                if (info["build_id"], info["object_ids"]) != build_ids[cut] or row["length"] != length:
                    raise ValueError("CRC boundary test used a different Plan build")
                if length == 128 and run == 0 and info["verified_inputs"] != 17024:
                    raise ValueError("CRC selected Plan lacks the incremental and offset differential")
                if polynomial == "ieee" and length < 128 and info["planned_selected"] != "base":
                    raise ValueError("IEEE CRC Plan violates the registered length safety minimum")
        if available:
            raise ValueError("unverified CRC archive members")
    return {polynomial: row["decision"] for polynomial, row in summary["results"].items()}


def main():
    root = Path(__file__).resolve().parents[1] / "docs/evidence"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, nargs="?", default=root / "vort_crc_calibration")
    parser.add_argument("--corpus", type=Path, default=root / "vort_crc_corpus")
    args = parser.parse_args()
    print("Frozen Vort CRC samples and policy decisions verified", check(args.directory, args.corpus))


if __name__ == "__main__":
    main()
