"""Compare NEON lookup strategies with the pinned imx PNG expansion kernel."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path
import platform
import statistics
import subprocess
import tempfile
import time

from PIL import Image, __version__ as pillow_version

from comparison.stats import paired, percentile
from comparison.build import text_size


IMX = "37d2bee365372e1a35a9c56e892cd51b21261da8"
INDEXED = "src/codecs/png/decode/indexed"
IMAGES = "docs/evidence/png-quantized-grayscale"
MODES = ("imx", "per_lane", "tbl1", "tbl2_tbl4")
FIXTURES = ("l16-33x9-display-plain.png", "la32f-33x9-display-plain.png")
INPUTS = {"image": 1, "repeated_l1": 32, "repeated_large": 65536}


def digest(data):
    return hashlib.sha256(data).hexdigest()


def run(args, directory):
    repo = Path(__file__).resolve().parents[1]
    def command(argv, **kwargs):
        return subprocess.run(argv, cwd=repo, check=True, timeout=120, capture_output=True, **kwargs).stdout

    sources = ("src/error.zig", f"{INDEXED}/rgb8.zig", f"{INDEXED}/rgb8/word8.zig", f"{INDEXED}/sections.zig")
    to_extract = (*sources, *(f"{IMAGES}/{name}" for name in FIXTURES))
    snapshot = directory / "imx"
    snapshot.mkdir()
    imx = args.imx.resolve()
    # Read these known paths at the recorded revision, regardless of checkout state.
    for name in to_extract:
        dest = snapshot / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(command(["git", "-C", imx, "show", f"{IMX}:{name}"]))
    module = snapshot / "root.zig"
    module.write_text(f'const palette = @import("{INDEXED}/rgb8.zig");\n' +
                      "".join(f"pub const {name} = palette.{name};\n"
                              for name in ("expandRgbWords", "fillRgbWordLookup", "RgbWordLookup")))
    flags = ["-OReleaseFast", "-target", "aarch64-macos", "-mcpu=baseline"]
    binary = directory / "palette"
    argv = [args.zig, "build-exe", "-fllvm", "-lc", *flags, "--dep", "zev", "--dep", "imx_rgb8",
            "-Mroot=bench/palette_lookup/main.zig", *flags, "-Mzev=src/root.zig",
            *flags, f"-Mimx_rgb8={module}", f"-femit-bin={binary}", "--cache-dir", str(directory / "cache")]
    start = time.monotonic()
    subprocess.run(argv, cwd=repo, check=True, timeout=120)
    build_seconds = time.monotonic() - start
    raw = []
    cases = []
    for name in FIXTURES:
        png = snapshot / IMAGES / name
        with Image.open(png) as source:
            if source.mode != "P":
                raise RuntimeError(f"{png.name} is not an indexed PNG")
            table = bytes(source.getpalette())
            decoded = source.tobytes()
        palette = directory / "palette.bin"
        palette.write_bytes(table)
        inputs = {f"prefix_{n}": decoded[:n] for n in (15, 16, 17, 31, 32, 33)}
        inputs.update({label: decoded * repeats for label, repeats in INPUTS.items()})
        for label, data in inputs.items():
            indices = directory / "indices.bin"
            indices.write_bytes(data)
            results = []
            for process in range(args.processes):
                output = command([binary, palette, indices, str(args.rounds)], text=True)
                samples = list(map(json.loads, output.splitlines()))
                values = {}
                if len(samples) != 2 * args.rounds * len(MODES):
                    raise RuntimeError("incomplete sample matrix")
                for offset, sample in enumerate(samples):
                    phase, index = divmod(offset, args.rounds * len(MODES))
                    round_no, position = divmod(index, len(MODES))
                    selected = MODES[(round_no // 2 + (position if round_no % 2 == 0 else len(MODES) - 1 - position)) % len(MODES)]
                    if ((sample["prepare"], sample["round"], sample["mode"]) != (bool(phase), round_no, selected) or
                            min(sample["iterations"], sample["ns"]) <= 0):
                        raise RuntimeError("invalid paired sample order or timing")
                    values.setdefault((phase, selected), []).append(sample["ns"] / sample["iterations"])
                    raw.append(dict(sample, fixture=name, input=label, process=process))
                results.append([{
                    "prepare": bool(phase),
                    "timing_ns": {mode: {"median": statistics.median(values[phase, mode]),
                                         "p95": percentile(values[phase, mode], .95)} for mode in MODES},
                    "ratios": {mode: paired(values[phase, mode], values[phase, "tbl2_tbl4"])
                               for mode in MODES[:-1]},
                } for phase in (0, 1)])
            cases.append({"file": name, "file_sha256": digest(png.read_bytes()),
                          "palette_sha256": digest(table), "palette_entries": len(table) // 3,
                          "input": label, "pixels": len(data), "indices_sha256": digest(data), "processes": results})
            print(name, label, "timing with prepared table and with preparation",
                  [{mode: round(statistics.median(p[phase]["timing_ns"][mode]["median"] for p in results), 2)
                    for mode in MODES} for phase in (0, 1)], flush=True)
    encoded = "".join(json.dumps(row) + "\n" for row in raw).encode()
    archive = gzip.compress(encoded, mtime=0)
    args.output.mkdir(parents=True, exist_ok=True)
    (args.output / "samples.ndjson.gz").write_bytes(archive)
    (args.output / "summary.json").write_text(json.dumps({
        "schema": "zev.palette-lookup/1", "imx": IMX, "host": platform.platform(),
        "cpu": command(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip(),
        "zig": command([args.zig, "version"], text=True).strip(),
        "pillow": pillow_version,
        "executable_sha256": digest(binary.read_bytes()),
        "executable_text_bytes": text_size(binary),
        "source_sha256": {name: digest((repo / name).read_bytes()) for name in
                          ("bench/palette_lookup/main.zig", "src/ops/lookup.zig", "src/ops/lookup_neon.zig")},
        "imx_source_sha256": {name: digest((snapshot / name).read_bytes()) for name in sources},
        "build": [str(arg) for arg in argv], "build_seconds": build_seconds,
        "rounds": args.rounds, "samples_sha256": digest(archive), "raw_sha256": digest(encoded), "cases": cases,
    }, indent=2) + "\n")
    (args.output / "palette").write_bytes(binary.read_bytes())


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--imx", type=Path, required=True)
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--processes", type=int, default=5)
    parser.add_argument("--rounds", type=int, default=16)
    args = parser.parse_args()
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        parser.error("this comparison requires macOS AArch64 NEON")
    if args.processes < 1 or args.rounds < 8 or args.rounds % 8:
        parser.error("use positive processes and a positive multiple of eight rounds")
    with tempfile.TemporaryDirectory(prefix="zev-palette-") as temp:
        run(args, Path(temp).resolve())


if __name__ == "__main__":
    main()
