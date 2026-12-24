"""Build original and vectorized real-library adapters, never a compatibility shim."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import time


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--highway", type=Path, required=True)
    parser.add_argument("--fearless", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--clang", default="clang++")
    parser.add_argument("--cargo", default="cargo")
    args = parser.parse_args()
    root = Path(__file__).resolve().parent
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=True)
    records = []

    def command(argv, env=None):
        start = time.monotonic()
        result = subprocess.run([str(x) for x in argv], env=env, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        records.append({"argv": [str(x) for x in argv], "seconds": time.monotonic() - start,
                        "exit_code": result.returncode, "output": result.stdout})
        (out / "commands.json").write_text(json.dumps(records, indent=2) + "\n")
        if result.returncode:
            raise RuntimeError(result.stdout)

    hwy = args.highway.resolve()
    flags = [args.clang, "-std=c++17", "-O3", "-DNDEBUG", "-fno-exceptions", "-fno-rtti",
             "-fno-lto", "-fno-fast-math", "-ffp-contract=off", "-march=native",
             "-I" + str(hwy), "-I" + str(root.parent)]
    command(flags + ["-DHWY_COMPILE_ONLY_STATIC", "-c", root / "highway.cc", "-o", out / "highway-vector.o"])
    command(flags + ["-DHWY_COMPILE_ONLY_STATIC", "-DZEV_HWY_NATIVE_STATIC", "-DZEV_HWY_NAMESPACE=zev_highway_native",
                     "-c", root.parent / "lexical_highway.cc", "-o", out / "highway-native.o"])
    base = [x for x in flags if x != "-march=native"] + ["-march=x86-64"]
    command(base + ["-c", root.parent / "lexical_highway.cc", "-o", out / "highway-original.o"])
    for name in ("targets", "abort"):
        command(base + ["-c", hwy / ("hwy/" + name + ".cc"), "-o", out / (name + ".o")])
    command(["ar", "rcs", out / "highway.a", *[out / x for x in
             ("highway-vector.o", "highway-native.o", "highway-original.o", "targets.o", "abort.o")]])
    rust = out / "rust"
    rust.mkdir(exist_ok=True)
    (rust / "lib.rs").write_text("#[path=" + json.dumps(str(root.parent / "fearless.rs")) + "] mod original;\n"
                               "#[path=" + json.dumps(str(root / "fearless.rs")) + "] mod vector;\n")
    manifest = "\n".join(["[package]", 'name="zev_lexical_strong_comparison"', 'version="0.0.0"', 'edition="2024"',
                           "[lib]", 'path="lib.rs"', 'crate-type=["staticlib"]', "[dependencies]",
                           "fearless_simd={path=" + json.dumps(str(args.fearless.resolve() / "fearless_simd")) + "}",
                           "[profile.release]", "opt-level=3", "codegen-units=1", "lto=false", 'panic="abort"', ""])
    (rust / "Cargo.toml").write_text(manifest)
    command([args.cargo, "build", "--release", "--manifest-path", rust / "Cargo.toml"],
            env=dict(os.environ, RUSTFLAGS="-C target-cpu=generic"))
    paths = [root / "highway.cc", root / "fearless.rs", root.parent / "lexical_highway.cc", root.parent / "fearless.rs",
             out / "highway.a", rust / "target/release/libzev_lexical_strong_comparison.a", rust / "Cargo.lock"]
    versions = {}
    for name, argv in (("clang", [args.clang, "--version"]), ("cargo", [args.cargo, "--version"]),
                       ("rustc", ["rustc", "--version", "--verbose"]), ("cpu", ["lscpu"])):
        result = subprocess.run(argv, text=True, capture_output=True)
        versions[name] = {"exit_code": result.returncode, "stdout": result.stdout, "stderr": result.stderr}
    (out / "identity.json").write_text(json.dumps({"scope": "Linux x86-64 host-only native comparison, strict ordered f64/BF16",
        "versions": versions, "files": {str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}}, indent=2) + "\n")
    print(out)


if __name__ == "__main__":
    main()
