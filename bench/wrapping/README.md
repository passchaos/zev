# u64 modular sum: Zev and real Highway

This benchmark calls the public `sumTreeAs(u64, u64, src, .wrapping)` API and
three real Highway static AVX2 implementations with 1/2/4 independent vector
accumulators. Each Highway implementation reduces horizontally only after its
vector loops and reads an exact scalar tail. All implementations compute modulo
2^64, including overflow, with no padding requirement.

From the repository root (Linux x86-64-v3 host, Zig 0.16, real Highway checkout):

```sh
python3 -B tools/benchmark_wrapping.py \
  --highway /path/to/highway --output /tmp/opencode/new-wrapping-results \
  --cpus 4,24 --cxx clang++-21 --processes 3 --rounds 12
python3 -B bench/wrapping/summarize.py /tmp/opencode/new-wrapping-results/raw
```

The output directory must not exist. CPU IDs are host-specific. Highway is pinned
to `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`; tracked modifications are rejected.
Use `--cxx g++` in another new output directory to compare a different C++ compiler.
`--build-only` compiles and records identities but runs neither correctness nor
timing. `--baseline-ref` defaults to the previous Zev release `fd52ddd`.

The driver checks five input patterns, 157 lengths and eight element offsets,
including full-width overflow data, against a volatile scalar unsigned oracle.
Its six slots (old A/A, new, Highway 1/2/4) share one noinline indirect-call timer.
Twelve rounds balance slot positions using rotations and reversals. Timed data
is full-width seeded random u64 at address 8 mod 64, across 52 lengths including
all 0..33. Full round-level samples are retained.

Two Zig export declaration orders provide layout variation, not randomized code
placement. Both use identical compiler flags and the same C++ objects; no LTO.
All Zig modules explicitly repeat ReleaseFast and x86-64-v3. Builds finish before
serial process/core/layout sampling starts. Run without unrelated CPU-heavy work.

Ratios greater than one favor new Zev. Per-round old time is min(A,A), and the
Highway comparison uses the minimum of all three competitors each round. This
conservatively favors Highway but is NOT a deployable dispatcher. Take medians
within each process and then across processes; ranges are not confidence intervals.
The summary rejects incomplete length matrices, duplicate/missing rounds, invalid
sampling order, and wrong iteration counts. Source/build hashes and command arrays
are recorded in metadata. Guard-page tests are separate from benchmark correctness.

This is a particular u64 workload on a particular host/ISA, not a blanket claim
that Zev beats every Highway workload or every industry implementation.
