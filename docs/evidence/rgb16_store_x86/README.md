# AVX2 RGB16 exact interleaved store

`Block(u16/i16, .{ .fixed = 16 }).storeInterleaved(3, ...)`
interleaves each 128-bit half, joins the resulting fragments, and stores
exactly 96 bytes. The AVX2 LLVM path uses three 32-byte stores. An
explicit blend keeps LLVM from splitting a shared input load into
broadcasts. The same common lane-joining helper serves RGB8.

On i9-13900K logical CPU 6, each of ten cases has 72 pairs across three
processes. All four implementations are in one executable. The input
covers aligned and one-word-offset destinations, one through 4096
16-pixel blocks, and independent u16 channel patterns. Every measured
child phase verifies all output samples and the adjacent guards.
Timings use Zig 0.16 LLVM ReleaseFast x86-64-v3 and Clang 21.
The direct Highway `StoreInterleaved3` entry uses `cf2ce3b1`.

Relative to Zev `9bd143c` generic packing, case median speedups range
from **2.03× to 3.55×**. Relative to Highway, they range from
**1.01× to 1.20×**. The single-block symbols are 371 B for the
generic path, 120 B for the specialized path, and 153 B for Highway.
Both signed and unsigned paths are covered by the exact-length and
protected-page tests.
[Raw samples and symbols](../archives.md) (`rgb16_store_x86/samples.tar.gz`) · [Paired statistics](summary.json)

Rebuilding the production specialization matches the measured
RGB16 machine code and masks byte for byte. The prior RGB8
32-lane store machine code also matches. The ReleaseSafe x86-64-v3
suite succeeds with 63 passes and five target-specific skips.
[Build identity](verified-build.txt) · [Tests](tests.txt)

The measured specialization is `280fe3c`. The source for the
compiler-selected blend prototype is reconstructed with `selects.py`.
Its original compiled object's SHA-256 is
`642744ac836aea0425dc43decc5b64f728a326c20f0f33a09b6158e97273b73b`.
The object code and raw samples establish that prototype's measurements.

## Replay

From the Zev repository root, restore the original samples.

```sh
record=docs/evidence/rgb16_store_x86
probe=.zig-cache/rgb16
mkdir -p "$probe"
cp "$record/summarize.py" "$probe/"
tar -xzf "$record/samples.tar.gz" -C "$probe"
python3 "$probe/summarize.py"
```

For a fresh run, keep Highway pinned to
`cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66` and use the same target.

```sh
record=docs/evidence/rgb16_store_x86
probe=.zig-cache/rgb16
highway_src=/path/to/highway
mkdir -p "$probe" "$probe/baseline" "$probe/selects-src"
cp "$record/zev.zig" "$record/highway.cc" "$record/bench.c" "$record/summarize.py" "$probe/"
git archive 9bd143c src | tar -x -C "$probe/baseline"
git archive HEAD src | tar -x -C "$probe/selects-src"
python3 "$record/selects.py" "$probe/selects-src/src/interleaved/x86.zig"

build_rgb16_obj() {
    zig build-obj -fllvm -OReleaseFast -target x86_64-linux-gnu \
        -mcpu=x86_64_v3 --dep zev "-Mroot=$probe/zev.zig" \
        -OReleaseFast -target x86_64-linux-gnu -mcpu=x86_64_v3 \
        "-Mzev=$1" "-femit-bin=$2"
}
build_rgb16_obj "$probe/baseline/src/root.zig" "$probe/baseline.o"
objcopy --redefine-sym zev_rgb16_one=baseline_rgb16_one \
    --redefine-sym zev_rgb16_all=baseline_rgb16_all "$probe/baseline.o"
build_rgb16_obj "$probe/selects-src/src/root.zig" "$probe/selects.o"
objcopy --redefine-sym zev_rgb16_one=selects_rgb16_one \
    --redefine-sym zev_rgb16_all=selects_rgb16_all "$probe/selects.o"
build_rgb16_obj src/root.zig "$probe/candidate.o"
clang++-21 -std=c++17 -O3 -DNDEBUG -march=x86-64-v3 \
    -fcf-protection=none -DHWY_DISABLE_PCLMUL_AES -DHWY_COMPILE_ONLY_STATIC \
    -I "$highway_src" -c "$probe/highway.cc" -o "$probe/highway.o"
clang-21 -std=c17 -Wall -Wextra -Werror -O2 -march=x86-64-v3 \
    "$probe/bench.c" "$probe/baseline.o" "$probe/selects.o" \
    "$probe/candidate.o" "$probe/highway.o" -o "$probe/bench"
for pass in 1 2 3; do
    /usr/bin/time -f 'peak_rss_kib=%M elapsed_seconds=%e' \
        -o "$probe/peak-rss-pass$pass.txt" \
        taskset -c 6 "$probe/bench" > "$probe/cpu6-pass$pass.csv"
done
python3 "$probe/summarize.py"
```
