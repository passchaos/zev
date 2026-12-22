"""Build a deterministic Linux guest initramfs without host device/root operations."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path


def entry(name, mode, data=b"", inode=1, device=(0, 0)):
    encoded = name.encode() + b"\0"
    fields = [inode, mode, 0, 0, 2 if mode & 0o170000 == 0o040000 else 1,
              0, len(data), 0, 0, *device, len(encoded), 0]
    result = b"070701" + b"".join(f"{v:08x}".encode() for v in fields) + encoded
    result += b"\0" * (-len(result) % 4)
    result += data + b"\0" * (-len(data) % 4)
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--artifact", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--arch", choices=["riscv64", "x86_64"], default="riscv64")
    args = parser.parse_args()
    program = args.artifact.read_bytes()
    machine, label = {"riscv64": (243, "RVV"), "x86_64": (62, "x86 hotplug")}[args.arch]
    if program[:4] != b"\x7fELF" or program[4:6] != b"\x02\x01" or int.from_bytes(program[18:20], "little") != machine:
        raise RuntimeError("guest init must be little-endian ELF64 " + args.arch)
    items = [(".", 0o040755, b"", (0, 0)), ("proc", 0o040755, b"", (0, 0))]
    if args.arch == "x86_64":
        items.append(("sys", 0o040755, b"", (0, 0)))
    items.extend([("dev", 0o040755, b"", (0, 0)), ("dev/console", 0o020600, b"", (5, 1)),
                  ("init", 0o100755, program, (0, 0)), ("TRAILER!!!", 0, b"", (0, 0))])
    archive = b"".join(entry(name, mode, data, i + 1, device) for i, (name, mode, data, device) in enumerate(items))
    archive += b"\0" * (-len(archive) % 512)
    compressed = gzip.compress(archive, mtime=0)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_bytes(compressed)
    schema = "zev.rvv-initramfs/1" if args.arch == "riscv64" else "zev.x86-hotplug-initramfs/1"
    evidence = {"schema": schema, "status": "prepared", "entries": [x[0] for x in items],
                "artifact_sha256": hashlib.sha256(program).hexdigest(), "archive_sha256": hashlib.sha256(compressed).hexdigest(),
                "scope": "deterministic image preparation; does not prove guest boot or execution"}
    args.output.with_suffix(args.output.suffix + ".json").write_text(json.dumps(evidence, indent=2) + "\n")
    print(f"Prepared {label} initramfs " + evidence["archive_sha256"], flush=True)


if __name__ == "__main__":
    main()
