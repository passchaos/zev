"""Freeze real Zstd four-stream Huffman literals from repository source bytes."""
import argparse
import ctypes
import hashlib
import json
from pathlib import Path
import subprocess


def sha(data):
    return hashlib.sha256(data).hexdigest()


def literals(frame):
    if frame[:4] != b"\x28\xb5\x2f\xfd": raise ValueError("not a Zstd frame")
    descriptor = frame[4]
    single = bool(descriptor & 32)
    fcs = [1 if single else 0, 2, 4, 8][descriptor >> 6]
    offset = 5 + (0 if single else 1) + [0, 1, 2, 4][descriptor & 3] + fcs
    previous_tree = None
    block = 0
    while offset + 3 <= len(frame):
        header = int.from_bytes(frame[offset:offset + 3], "little")
        offset += 3
        kind, size = (header >> 1) & 3, header >> 3
        physical = 1 if kind == 1 else size
        payload = frame[offset:offset + physical]
        if len(payload) != physical: raise ValueError("truncated block")
        offset += physical
        if kind == 2 and payload and payload[0] & 3 in {2, 3}:
            literal_kind, form = payload[0] & 3, (payload[0] >> 2) & 3
            width, header_len = [(10, 3), (10, 3), (14, 4), (18, 5)][form]
            value = int.from_bytes(payload[:header_len], "little")
            regenerated = (value >> 4) & ((1 << width) - 1)
            compressed = (value >> (4 + width)) & ((1 << width) - 1)
            data = payload[header_len:header_len + compressed]
            if len(data) != compressed: raise ValueError("truncated literals")
            if literal_kind == 2:
                tree_len = 1 + (data[0] if data[0] < 128 else (data[0] - 126) // 2)
                previous_tree = data[:tree_len]
                data = data[tree_len:]
            if form != 0 and previous_tree and len(data) >= 6:
                lengths = [int.from_bytes(data[i:i + 2], "little") for i in [0, 2, 4]]
                lengths.append(len(data) - 6 - sum(lengths))
                if min(lengths) <= 0 or 3 * ((regenerated + 3) // 4) > regenerated:
                    raise ValueError("invalid four-stream geometry")
                return previous_tree, data[6:], lengths, regenerated, block
        block += 1
        if header & 1: break
    raise ValueError("frame has no four-stream compressed literals")


def create(repo, output, library):
    if (output / "manifest.json").exists(): raise FileExistsError("preserve the existing frozen corpus")
    lib = ctypes.CDLL(str(library))
    lib.ZSTD_compressBound.argtypes = [ctypes.c_size_t]; lib.ZSTD_compressBound.restype = ctypes.c_size_t
    lib.ZSTD_compress.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int]; lib.ZSTD_compress.restype = ctypes.c_size_t
    lib.ZSTD_decompress.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t]; lib.ZSTD_decompress.restype = ctypes.c_size_t
    lib.ZSTD_isError.argtypes = [ctypes.c_size_t]; lib.ZSTD_isError.restype = ctypes.c_uint
    lib.ZSTD_versionString.restype = ctypes.c_char_p
    output.mkdir(parents=True, exist_ok=True)
    cases = []
    for name, source in [("design", "docs/design.md"), ("core", "src/core_tests.zig"), ("ops", "src/ops.zig"), ("decoder", "bench/reference/vort_huffman/literals/huffman_x2.zig")]:
        original = (repo / source).read_bytes()
        raw = (original * ((65536 + len(original) - 1) // len(original)))[:65536]
        src = ctypes.create_string_buffer(raw)
        compressed = ctypes.create_string_buffer(lib.ZSTD_compressBound(len(raw)))
        size = lib.ZSTD_compress(compressed, len(compressed), src, len(raw), 1)
        if lib.ZSTD_isError(size): raise RuntimeError("Zstd compression failed")
        frame = compressed.raw[:size]
        decoded = ctypes.create_string_buffer(len(raw))
        restored = lib.ZSTD_decompress(decoded, len(raw), compressed, size)
        if lib.ZSTD_isError(restored) or restored != len(raw) or decoded.raw != raw:
            raise RuntimeError("independent Zstd frame roundtrip failed")
        weights, streams, lengths, regenerated, block = literals(frame)
        files = {}
        for suffix, data in [("weights", weights), ("streams", streams), ("frame", frame), ("input", raw)]:
            path = output / f"{name}.{suffix}.bin"; path.write_bytes(data)
            files[suffix] = {"file": path.name, "sha256": sha(data), "bytes": len(data)}
        cases.append({"name": name, "source": source, "source_sha256": sha(original), "input_sha256": sha(raw), "input_bytes": len(raw),
                      "files": files, "lengths": lengths, "output_bytes": regenerated, "block": block,
                      "tree_encoding": "fse" if weights[0] < 128 else "direct"})
    manifest = {"schema": "zev.huffman-corpus/1", "source_revision": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=repo, text=True).strip(),
                "encoder": {"version": lib.ZSTD_versionString().decode(), "library_sha256": sha(library.read_bytes()), "level": 1},
                "scope": "real compressed Huffman literals from 64KiB repeated source bytes; not a calibration holdout", "cases": cases}
    (output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    return manifest


def zig_module(output, manifest):
    lines = ["pub const Case = struct { name: []const u8, weights: []const u8, streams: []const u8, frame: []const u8, input: []const u8, lengths: [4]u32, output_bytes: usize };", "pub const cases = [_]Case{"]
    for case in manifest["cases"]:
        fields = [".name = " + json.dumps(case["name"])]
        for key in ["weights", "streams", "frame", "input"]:
            fields.append("." + key + " = @embedFile(" + json.dumps(case["files"][key]["file"]) + ")")
        fields.extend([".lengths = .{" + ",".join(map(str, case["lengths"])) + "}", ".output_bytes = " + str(case["output_bytes"])])
        lines.append("    .{" + ", ".join(fields) + "},")
    lines.append("};")
    (output / "fixture.zig").write_text("\n".join(lines) + "\n")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--zstd-library", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    manifest = create(Path(__file__).resolve().parents[2], args.output, args.zstd_library)
    zig_module(args.output, manifest)
    print([(case["name"], case["output_bytes"], case["tree_encoding"]) for case in manifest["cases"]])


if __name__ == "__main__":
    main()
