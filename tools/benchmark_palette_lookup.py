"""Compare exact RGB expansion on fixed PNG index planes."""
import argparse
import gzip
import hashlib
import json
import os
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
ZEV_BEFORE = "b8b2080994c3aa041caeef14559ca00844ad2a11"
INDEXED = "src/codecs/png/decode/indexed"
IMAGES = "docs/evidence/png-quantized-grayscale"
MODES = ("imx", "per_lane", "tbl1", "tbl2_tbl4")
AVX2_MODES = ("imx", "highway", "highway_gather", "zev_before", "zev_avx2", "zev_packed")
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
    x86 = args.highway is not None
    modes = AVX2_MODES if x86 else MODES
    flags = ["-OReleaseFast", "-target", "x86_64-linux-gnu", "-mcpu=x86_64_v3"] if x86 else [
        "-OReleaseFast", "-target", "aarch64-macos", "-mcpu=baseline"]
    binary = directory / "palette"
    dependencies = ["--dep", "zev", "--dep", "imx_rgb8"]
    link_objects = []
    baseline_modules = []
    native = {}
    files = ["bench/palette_lookup/main.zig", "src/ops/lookup.zig", "src/ops/lookup_neon.zig"]
    start = time.monotonic()
    if x86:
        highway = args.highway.resolve()
        if command(["git", "-C", highway, "status", "--porcelain", "--untracked-files=no"]):
            raise RuntimeError("Highway checkout must have clean tracked sources")
        before = directory / "zev-before"
        before.mkdir()
        revision = command(["git", "rev-parse", "--verify", "--end-of-options", f"{args.zev_before}^{{commit}}"], text=True).strip()
        subprocess.run(["tar", "-xf", "-", "-C", before],
                       input=command(["git", "archive", revision, "src"]), check=True, timeout=120)
        dependencies += ["--dep", "zev_before"]
        baseline_modules = [*flags, f"-Mzev_before={before / 'src/root.zig'}"]
        adapter = "bench/palette_lookup/highway.cc"
        highway_object = directory / "highway.o"
        cxx = [args.cxx, "-std=c++17", "-O3", "-DNDEBUG", "-march=x86-64-v3", "-fcf-protection=none", "-DHWY_DISABLE_PCLMUL_AES",
               "-DHWY_COMPILE_ONLY_STATIC", "-I", highway, "-c", adapter, "-o", highway_object]
        compile_highway = subprocess.run(cxx, cwd=repo, check=True, timeout=120)
        link_objects.append(str(highway_object))
        files += [adapter, "bench/palette_lookup/packed_avx2.zig", "src/block.zig", "src/ops/gather_x86.zig",
                  "src/ops/lookup_x86.zig", "src/interleaved.zig", "src/interleaved/x86.zig", "src/intrinsics/x86_avx2.zig",
                  "tools/benchmark_palette_lookup.py"]
        cpuinfo = Path("/proc/cpuinfo").read_text().splitlines()
        native = {
            "cpu": next(row.split(":", 1)[1].strip() for row in cpuinfo if row.startswith("model name")),
            "logical_cpu": args.cpu,
            "highway": command(["git", "-C", highway, "rev-parse", "HEAD"], text=True).strip(),
            "zev_before": revision,
            "highway_build": list(map(str, compile_highway.args)),
            "cxx": command([args.cxx, "--version"], text=True).splitlines()[0],
        }
    else:
        native["cpu"] = command(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
    argv = [args.zig, "build-exe", "-fllvm", "-lc", *link_objects, *flags, *dependencies,
            "-Mroot=bench/palette_lookup/main.zig", *flags, "-Mzev=src/root.zig",
            *flags, f"-Mimx_rgb8={module}", *baseline_modules, f"-femit-bin={binary}", "--cache-dir", str(directory / "cache")]
    subprocess.run(argv, cwd=repo, check=True, timeout=120)
    build_seconds = time.monotonic() - start
    if x86:
        text_bytes = next(int(row.split()[1]) for row in command(["size", "-A", binary], text=True).splitlines()
                          if row.split()[:1] == [".text"])
        os.sched_setaffinity(0, {args.cpu})
    else:
        text_bytes = text_size(binary)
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
        if x86:
            inputs.update({f"prefix_{n}": decoded[:n] for n in (7, 8, 9, 63, 64, 65)})
            inputs["all_indices"] = bytes(range(256)) * 17
        inputs.update({label: decoded * repeats for label, repeats in INPUTS.items()})
        for label, data in inputs.items():
            indices = directory / "indices.bin"
            indices.write_bytes(data)
            results = []
            for process in range(args.processes):
                output = command([binary, palette, indices, str(args.rounds)], text=True)
                samples = list(map(json.loads, output.splitlines()))
                values = {}
                if len(samples) != 2 * args.rounds * len(modes):
                    raise RuntimeError("incomplete sample matrix")
                for offset, sample in enumerate(samples):
                    phase, index = divmod(offset, args.rounds * len(modes))
                    round_no, position = divmod(index, len(modes))
                    selected = modes[(round_no // 2 + (position if round_no % 2 == 0 else len(modes) - 1 - position)) % len(modes)]
                    if ((sample["prepare"], sample["round"], sample["mode"]) != (bool(phase), round_no, selected) or
                            min(sample["iterations"], sample["ns"]) <= 0):
                        raise RuntimeError("invalid paired sample order or timing")
                    values.setdefault((phase, selected), []).append(sample["ns"] / sample["iterations"])
                    raw.append(dict(sample, fixture=name, input=label, process=process))
                results.append([{
                    "prepare": bool(phase),
                    "timing_ns": {mode: {"median": statistics.median(values[phase, mode]),
                                         "p95": percentile(values[phase, mode], .95)} for mode in modes},
                    "ratios": {mode: paired(values[phase, mode], values[phase, modes[-1]])
                               for mode in modes[:-1]},
                } for phase in (0, 1)])
            cases.append({"file": name, "file_sha256": digest(png.read_bytes()),
                          "palette_sha256": digest(table), "palette_entries": len(table) // 3,
                          "input": label, "pixels": len(data), "indices_sha256": digest(data), "processes": results})
            print(name, label, "timing with prepared table and with preparation",
                  [{mode: round(statistics.median(p[phase]["timing_ns"][mode]["median"] for p in results), 2)
                    for mode in modes} for phase in (0, 1)], flush=True)
    encoded = "".join(json.dumps(row) + "\n" for row in raw).encode()
    archive = gzip.compress(encoded, mtime=0)
    args.output.mkdir(parents=True, exist_ok=True)
    (args.output / "samples.ndjson.gz").write_bytes(archive)
    (args.output / "summary.json").write_text(json.dumps({
        "schema": "zev.palette-lookup/1", "imx": IMX, "host": platform.platform(), **native,
        "zig": command([args.zig, "version"], text=True).strip(),
        "pillow": pillow_version,
        "executable_sha256": digest(binary.read_bytes()),
        "executable_text_bytes": text_bytes,
        "source_sha256": {name: digest((repo / name).read_bytes()) for name in files},
        "imx_source_sha256": {name: digest((snapshot / name).read_bytes()) for name in sources},
        "build": [str(arg) for arg in argv], "build_seconds": build_seconds,
        "rounds": args.rounds, "samples_sha256": digest(archive), "raw_sha256": digest(encoded), "cases": cases,
    }, indent=2) + "\n")
    (args.output / "palette").write_bytes(binary.read_bytes())


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--imx", type=Path, required=True)
    parser.add_argument("--highway", type=Path, help="Highway checkout for Linux x86_64 AVX2")
    parser.add_argument("--zev-before", default=ZEV_BEFORE, help="Git revision for the Linux baseline")
    parser.add_argument("--cpu", type=int, help="Logical CPU to pin on Linux")
    parser.add_argument("--cxx", default="g++")
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--processes", type=int, default=5)
    parser.add_argument("--rounds", type=int)
    args = parser.parse_args()
    host = (platform.system(), platform.machine())
    if host == ("Linux", "x86_64"):
        if args.highway is None or args.cpu not in os.sched_getaffinity(0):
            parser.error("provide --highway and a logical --cpu from the current affinity mask")
        rounds_per_cycle = 2 * len(AVX2_MODES)
    elif host == ("Darwin", "arm64"):
        if args.highway is not None or args.cpu is not None:
            parser.error("--highway and --cpu apply only to Linux x86_64")
        rounds_per_cycle = 2 * len(MODES)
    else:
        parser.error("this comparison requires macOS AArch64 NEON or Linux x86_64 AVX2")
    if args.rounds is None:
        args.rounds = 2 * rounds_per_cycle
    if args.processes < 1 or args.rounds < rounds_per_cycle or args.rounds % rounds_per_cycle:
        parser.error(f"use positive processes and a positive multiple of {rounds_per_cycle} rounds")
    with tempfile.TemporaryDirectory(prefix="zev-palette-") as temp:
        run(args, Path(temp).resolve())


if __name__ == "__main__":
    main()
