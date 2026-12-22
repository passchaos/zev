"""Recompute frozen Hetu lexical policy selection from the archived samples."""
import argparse
import gzip
import json
from pathlib import Path
import tarfile

from comparison.lexical_replay import CRITICAL, CRITICAL_RUNS, RUNS, THRESHOLDS, corpus, decide, sample_stats
from freeze_hetu_lexical import HETU, sha


def check(directory, corpus_dir):
    summary = json.loads((directory / "summary.json").read_text())
    environment = json.loads((directory / "environment.json").read_text())
    if (summary["schema"] != "zev.hetu-lexical-calibration/1" or summary["default_library_policy_changed"] or
            environment["zig"] != "0.16.0" or environment["hetu_oracle"]["commit"] != HETU):
        raise ValueError("wrong lexical provenance or default policy")
    banks = corpus(corpus_dir)
    for split, (_, manifest, _) in banks.items():
        expected = (f"hetu lexical verified: {manifest['calls_per_iteration']} options x {manifest['width']} columns; "
                    f"bank sha256={manifest['dataset_sha256']}")
        if environment["hetu_oracle"]["checks"][split] != expected:
            raise ValueError("missing actual Hetu execution for the frozen bank")
    builds = environment["builds"]
    if [row["threshold"] for row in builds] != list(THRESHOLDS):
        raise ValueError("missing lexical threshold build")
    for build in builds:
        if (build["workload"] != "lexical" or build["isa_audit"] != "isolated Zev direct/runtime consumers passed" or
                set(build["consumer_audits"]) != {"direct", "runtime"} or any(cmd["exit_code"] for cmd in build["commands"])):
            raise ValueError("missing lexical consumer audit or failed build")
        for mode, audit in build["consumer_audits"].items():
            if audit["status"] != "passed" or audit["build_id"] not in build["sizes"][f"{mode}_execution"]:
                raise ValueError("lexical final consumer identity differs")
    training, validation, critical = (summary[name] for name in ("training", "validation", "critical"))
    if (len(training), len(validation), len(critical)) != (len(THRESHOLDS), RUNS, len(CRITICAL) * CRITICAL_RUNS):
        raise ValueError("incomplete lexical sampling matrix")
    decision = decide(training, validation, critical)
    if decision != summary["decision"]:
        raise ValueError("stored lexical decision differs")
    archive_info = summary["sample_archive"]
    archive = directory / archive_info["file"]
    if sha(archive.read_bytes()) != archive_info["sha256"]:
        raise ValueError("corrupt lexical sample archive")
    with tarfile.open(archive, "r:gz") as packed:
        members = packed.getmembers()
        available = {member.name: member for member in members if member.isfile()}
        if len(available) != len(members) or len(available) != archive_info["members"]:
            raise ValueError("invalid lexical sample members")

        def verify(row, cut, label, bank=None, shape=None):
            filename = label + ".ndjson.gz"
            if row["file"] != filename or row["threshold"] != cut:
                raise ValueError("lexical sample identity differs")
            compressed = packed.extractfile(available.pop(filename)).read()
            raw = gzip.decompress(compressed)
            if sha(compressed) != row["archive_sha256"] or sha(raw) != row["raw_sha256"]:
                raise ValueError("lexical sample checksum differs")
            checked = sample_stats(raw.decode(), cut, bank, shape)
            if checked != row["result"]:
                raise ValueError("lexical sample statistics differ")
            return checked["metadata"]["build_id"], checked["metadata"]["object_ids"]

        identities = {}
        for cut, row in zip(THRESHOLDS, training):
            identities[cut] = verify(row, cut, f"train-{cut}", bank=banks["training"])
            if identities[cut][1] != identities[None][1]:
                raise ValueError("threshold change rebuilt a lexical kernel object")
        cut = decision["threshold"]
        for index, row in enumerate(validation):
            if verify(row, cut, f"validation-{index}", bank=banks["validation"]) != identities[cut]:
                raise ValueError("different lexical Plan used for holdout")
        for index, row in enumerate(critical):
            shape, run = CRITICAL[index // CRITICAL_RUNS], index % CRITICAL_RUNS
            label = "-".join(map(str, shape))
            if tuple(row["shape"]) != shape or verify(row, cut, f"critical-{label}-{run}", shape=shape) != identities[cut]:
                raise ValueError("different lexical Plan or shape used at a boundary")
        if available:
            raise ValueError("unvalidated lexical sample members")
    return decision


def main():
    root = Path(__file__).resolve().parents[1] / "docs/evidence"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, nargs="?", default=root / "hetu_lexical_calibration")
    parser.add_argument("--corpus", type=Path, default=root / "hetu_lexical_corpus")
    args = parser.parse_args()
    print("Frozen Hetu lexical samples and policy verified", check(args.directory, args.corpus))


if __name__ == "__main__":
    main()
