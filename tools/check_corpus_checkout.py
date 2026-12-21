"""Verify frozen Huffman bytes under the current and Windows Git checkout rules."""
import hashlib
import json
from pathlib import Path
import subprocess


def main():
    repo = Path(__file__).resolve().parents[1]
    manifest_path = repo / "docs/evidence/huffman_corpus/manifest.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    checked = 0
    for case in manifest["cases"]:
        for receipt in case["files"].values():
            path = manifest_path.parent / receipt["file"]
            relative = path.relative_to(repo).as_posix()
            filtered = subprocess.run(
                ["git", "-c", "core.autocrlf=true", "cat-file", "--filters", "HEAD:" + relative],
                cwd=repo, stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True,
            ).stdout
            for label, data in [("worktree", path.read_bytes()), ("windows_checkout", filtered)]:
                if len(data) != receipt["bytes"] or hashlib.sha256(data).hexdigest() != receipt["sha256"]:
                    raise SystemExit("frozen corpus changed in " + label + ": " + relative)
            checked += 1
    print(json.dumps({"status": "passed", "files": checked, "windows_core_autocrlf": True}))


if __name__ == "__main__":
    main()
