"""Lossless deterministic compression for raw performance samples."""
import gzip
import hashlib
import io
import json
import tarfile


def write(path, text):
    raw = text.encode()
    with path.open("wb") as target:
        with gzip.GzipFile(filename="", mode="wb", fileobj=target, mtime=0) as stream:
            stream.write(raw)
    return {"file": path.name, "raw_sha256": hashlib.sha256(raw).hexdigest(),
            "archive_sha256": hashlib.sha256(path.read_bytes()).hexdigest()}


def pack(directory):
    files = sorted(directory.glob("*.ndjson.gz"))
    if not files: return
    target = directory / "samples.tar.gz"
    with target.open("wb") as destination:
        with gzip.GzipFile(filename="", mode="wb", fileobj=destination, mtime=0) as compressed:
            with tarfile.open(fileobj=compressed, mode="w") as archive:
                for path in files:
                    raw = path.read_bytes()
                    info = tarfile.TarInfo(path.name)
                    info.size, info.mode = len(raw), 0o644
                    archive.addfile(info, io.BytesIO(raw))
    with tarfile.open(target, "r:gz") as archive:
        assert len(archive.getmembers()) == len(files)
        for path in files:
            assert archive.extractfile(path.name).read() == path.read_bytes()
    summary = directory / "summary.json"
    if summary.exists():
        data = json.loads(summary.read_text())
        data["sample_archive"] = {"file": target.name, "sha256": hashlib.sha256(target.read_bytes()).hexdigest(), "members": len(files)}
        summary.write_text(json.dumps(data, indent=2) + "\n")
    for path in files: path.unlink()
