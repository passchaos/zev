"""Verify that duplicating a static kernel namespace produces a linker error."""
import argparse
import subprocess

parser = argparse.ArgumentParser()
parser.add_argument("--zig", required=True)
args = parser.parse_args()
result = subprocess.run([args.zig, "build", "test-kernels-static-compile", "-Dstatic-collision=true",
                         "-Doptimize=ReleaseSafe", "-j1"], capture_output=True, text=True, timeout=120)
output = result.stdout + result.stderr
if result.returncode == 0 or "duplicate symbol" not in output or "zev_" not in output:
    raise RuntimeError("expected static kernel namespace collision\n" + output[-6000:])
print("Duplicate static kernel namespace rejected by linker")
