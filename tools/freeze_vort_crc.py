"""Freeze the CRC update sequences for Vort's stored-gzip and VHDX readers."""
import argparse
import base64
import bz2
import gzip
import hashlib
import json
from pathlib import Path
import struct
import subprocess
import tempfile
import zlib


VORT = "e3146d052d12469dee4a54a6524ccc883a14225b"
QEMU_FIXTURE = "src/vhdx/testdata/qemu-9.2-dynamic.vhdx.bz2.b64"
GZIP_INPUTS = {
    "training": ("docs/checksum-dispatch.md", "docs/formats/zip.md", "docs/performance.md"),
    "validation": ("docs/formats/vhdx.md", "README.md", "docs/roadmap.md"),
}
MAGIC = b"zev.crc-bank/1\0\0"


def sha(data):
    return hashlib.sha256(data).hexdigest()


def crc32c(data, previous=0):
    state = previous ^ 0xffffffff
    for byte in data:
        state ^= byte
        for _ in range(8):
            state = (state >> 1) ^ (0x82f63b78 if state & 1 else 0)
    return state ^ 0xffffffff


def stored_chunks(wire, plain):
    if wire[:4] != b"\x1f\x8b\x08\x00":
        raise ValueError("expected gzip with no optional header fields")
    offset = 10
    chunks = []
    while True:
        header, length, inverse = struct.unpack_from("<BHH", wire, offset)
        offset += 5
        if header & 6 or length ^ inverse != 0xffff or length > len(wire) - offset - 8:
            raise ValueError("invalid stored block")
        chunks.append((wire[offset:offset+length], offset % 64))
        offset += length
        if header & 1:
            break
    crc, size = struct.unpack_from("<II", wire, offset)
    if offset + 8 != len(wire) or size != len(plain) or zlib.crc32(plain) != crc or b"".join(p for p, _ in chunks) != plain:
        raise ValueError("gzip footer or payload differs from source")
    return chunks, crc


def vhdx_groups(image):
    # Archive.init validates both headers, then the first valid region table.
    if image[:8] != b"vhdxfile":
        raise ValueError("invalid VHDX signature")
    for offset, length, signature in [(65536, 4096, b"head"), (131072, 4096, b"head"), (196608, 65536, b"regi")]:
        block = image[offset:offset+length]
        if len(block) != length or block[:4] != signature:
            raise ValueError("invalid VHDX metadata extent")
        expected, = struct.unpack_from("<I", block, 4)
        chunks = [(block[:4], 0), (bytes(4), 0), (block[8:], 8)]
        if crc32c(b"".join(part for part, _ in chunks)) != expected:
            raise ValueError("VHDX embedded checksum mismatch")
        yield chunks, expected


def serialize(kind, groups):
    bank = bytearray(MAGIC + struct.pack("<II", kind, len(groups)))
    manifest = []
    for source, chunks, expected in groups:
        bank.extend(struct.pack("<II", len(chunks), expected))
        state = 0
        for chunk, offset in chunks:
            state = (crc32c if kind else zlib.crc32)(chunk, state)
            bank.extend(struct.pack("<III", len(chunk), offset, state))
            bank.extend(chunk)
        if state != expected:
            raise ValueError("incremental state differs from the format checksum")
        manifest.append({"source": source, "lengths": [len(chunk) for chunk, _ in chunks],
                         "offsets_mod64": [offset for _, offset in chunks], "digest": expected})
    return bytes(bank), manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--vort", type=Path, required=True)
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    vort = args.vort.resolve()
    git = ["git", "-C", str(vort)]
    if subprocess.check_output([*git, "rev-parse", "HEAD"], text=True).strip() != VORT or subprocess.check_output([*git, "status", "--porcelain"]):
        raise RuntimeError("use a clean Vort checkout at " + VORT)
    if args.output.exists() and any(args.output.iterdir()):
        raise RuntimeError("choose an empty output directory to freeze a new corpus")
    args.output.mkdir(parents=True, exist_ok=True)
    root = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory(prefix="zev-vort-crc-") as tmp:
        folder = Path(tmp)
        exe = folder / "vort-corpus"
        subprocess.run([args.zig, "build-exe", "-OReleaseFast", "--dep", "vort",
                        f"-Mroot={root / 'bench/comparison/crc/vort_corpus.zig'}", "-OReleaseFast",
                        f"-Mvort={vort / 'src/root.zig'}", f"-femit-bin={exe}", "--cache-dir", str(folder / "cache")], check=True)
        for split, inputs in GZIP_INPUTS.items():
            gzip_groups = []
            for path in inputs:
                source = (vort / path).read_bytes()
                output = folder / "stored.gz"
                subprocess.run([exe, "gzip", vort / path, output], check=True)
                wire = output.read_bytes()
                gzip_groups.append(({"path": path, "sha256": sha(source), "wire_sha256": sha(wire)}, *stored_chunks(wire, source)))
            image_path = folder / "fixture.vhdx"
            if split == "training":
                source_path = "docs/checksum-dispatch.md"
                subprocess.run([exe, "vhdx", vort / source_path, image_path], check=True)
            else:
                source_path = QEMU_FIXTURE
                image_path.write_bytes(bz2.decompress(base64.b64decode((vort / source_path).read_bytes())))
                subprocess.run([exe, "check-vhdx", image_path], check=True)
            image = image_path.read_bytes()
            source = {"path": source_path, "sha256": sha((vort / source_path).read_bytes()), "wire_sha256": sha(image)}
            for kind, name, groups in [(0, "ieee", gzip_groups), (1, "castagnoli", [(source, *g) for g in vhdx_groups(image)])]:
                bank, manifest = serialize(kind, groups)
                base = args.output / f"{split}-{name}"
                compressed = gzip.compress(bank, mtime=0)
                base.with_suffix(".bin.gz").write_bytes(compressed)
                base.with_suffix(".json").write_text(json.dumps({"schema": "zev.vort-crc-corpus/1", "source_commit": VORT,
                    "split": split, "polynomial": name, "sha256": sha(bank), "compressed_sha256": sha(compressed),
                    "groups": manifest}, indent=2) + "\n")


if __name__ == "__main__":
    main()
