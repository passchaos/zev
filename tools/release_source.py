"""Prepare and identify the source archive shared by the release checks."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path
import subprocess

from release_report_checks import read_json, require, sha256


ARCHIVE = "zev.tar.gz"
MANIFEST = "candidate.json"
SOURCE_DIR = "zig-out/release-source"
SOURCE_SCHEMA = "zev.release-source/1"
SOURCE_REPORT = "zig-out/archive-package.json"


def checkout_commit(repo):
    return subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=repo, text=True).strip()


def checkout_tar(repo, commit):
    return subprocess.check_output(["git", "-c", "tar.umask=0022", "archive", "--format=tar", "--prefix=zev/", commit],
                                   cwd=repo, timeout=120)


def prepare(directory, repo):
    commit = checkout_commit(repo)
    raw = checkout_tar(repo, commit)
    archive = gzip.compress(raw, mtime=0)
    directory.mkdir(parents=True, exist_ok=True)
    (directory / ARCHIVE).write_bytes(archive)
    candidate = {
        "schema": SOURCE_SCHEMA, "status": "prepared", "commit": commit,
        "archive_sha256": hashlib.sha256(archive).hexdigest(), "archive_bytes": len(archive),
    }
    (directory / MANIFEST).write_text(json.dumps(candidate, indent=2) + "\n", encoding="utf-8")
    return candidate


def read_candidate(directory, commit):
    candidate = read_json(directory / MANIFEST)
    require(candidate["schema"] == SOURCE_SCHEMA and candidate["status"] == "prepared" and candidate["commit"] == commit,
            "source candidate does not match the checkout commit")
    archive = directory / ARCHIVE
    require(sha256(archive) == candidate["archive_sha256"] and archive.stat().st_size == candidate["archive_bytes"],
            "source candidate archive digest or size differs from its manifest")
    return candidate


def verify_checkout(candidate, directory, repo):
    # Ignore gzip container differences when comparing with the Git tree.
    with gzip.open(directory / ARCHIVE, "rb") as stream:
        actual = hashlib.file_digest(stream, "sha256").hexdigest()
    expected = hashlib.sha256(checkout_tar(repo, candidate["commit"])).hexdigest()
    require(actual == expected, "source candidate contents differ from the committed source archive")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    candidate = prepare(args.output, Path.cwd())
    print(f"release source prepared for {candidate['commit']} sha256={candidate['archive_sha256']}")


if __name__ == "__main__":
    main()
