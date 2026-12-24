# Ordinary lexical: strengthened real-library comparisons

This is a Linux x86-64 **host-only direct-object** comparison. It measures the
public workload `lexicalMeans` in the old/new Zev source snapshots, separately
from the unchanged fixed-eight-column implementation. It is not a runtime Plan,
whole application, or universal best-implementation benchmark.

## Reference implementations

The original Highway static/dynamic/native and Fearless static/dynamic adapters
remain unchanged. Additional independent paths avoid using only those original
scratch-conversion loops as the competing implementations:

- Highway vector u16→u32→f32→f64 conversion, with 1/2/4 independent column groups;
- Fearless fixed-eight-column widening/combining, vector f64 accumulation,
  narrowing and BF16 rounding.

All preserve column-wise token order, begin from positive zero, convert to f32,
and perform BF16 nearest-even rounding. C++ uses `-fno-fast-math
-ffp-contract=off`; Rust does not enable fast-math. Native Highway objects and
Zev objects target the actual host; Fearless runtime dispatch chooses the legal
backend. This executable must not be distributed as a portable baseline.

`verify.zig` checks all widths 0–65, eight element-aligned input offsets, empty and
repeated token lists, cancellation, special values, error rollback, sentinels and
all 65,536 BF16 encodings. Finite outputs and each single-token conversion are
bit-exact. For multi-operand NaN arithmetic, cross-compiler payload/sign selection
is unspecified: the foreign-adapter validator requires NaN classification there,
not equal payloads. This does **not** weaken Zev's separate ordered-kernel tests.
All timed synthetic inputs are finite and every timed output is checked bitwise.

## Build and run

Use real pinned sources, not a compatibility shim. The initial reference pins
are Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66` and Fearless
`a0fac979d4c859921e0b337496445494cc1167a6`. Keep each checkout/archive immutable.

```sh
python3 bench/comparison/lexical_optimized/build_foreign.py \
  --highway /path/to/highway --fearless /path/to/fearless \
  --output /tmp/zev-lexical-foreign --clang clang++ --cargo cargo
python3 bench/comparison/lexical_optimized/run.py \
  --foreign /tmp/zev-lexical-foreign --output /tmp/zev-lexical-new-run \
  --zig /path/to/zig --cpus 6,8 --processes 3 --rounds 20 \
  --frozen-corpus docs/evidence/hetu_lexical_corpus
python3 bench/comparison/lexical_optimized/report.py /tmp/zev-lexical-new-run
python3 bench/comparison/lexical_optimized/test_report.py
```

Use CPU IDs valid for the machine's affinity set. `--baseline` defaults to
`357c60c`; `--candidate-revision` defaults to `WORKTREE`, or accepts an immutable
Git revision. Each output directory must be new. `--build-only` validates and
builds without sampling; `--frozen-only` measures just the two existing frozen
Hetu sequences after validating their corpus hashes and independent golden data.
The replay preserves original token IDs, 248,320-row virtual shape, 4,096 columns
and 4,680-byte tensor offset; only fetched rows are initialized, and every token
is checked to refer to such a row before timing.

## Evidence boundaries

Each independent process rotates 13 modes and alternates their direction. One
indirect-call timing loop is shared by every implementation. Warmup, allocation,
output validation and preparation are outside the measured loop. Frozen-sequence
samples include all calls in the sequence, but not model parsing, tokenizer or
file I/O. Inputs/outputs are reused and therefore hot; the synthetic large table
is not proof of cold-cache or whole-deployment throughput.

The report validates the full shape/round/order/iteration/output matrix, retains
all conditions, and compares new ordinary Zev against the **per-round fastest
measured** Highway and Fearless adapters, not their slowest static modes. The
bootstrap intervals are within-process paired-round intervals. Independent
process results remain separate; they are not silently pooled into a stronger
confidence claim. No overhead subtraction, post-hoc normalization, subset-based
promotion, or runtime default-policy change is performed. Compiler differences,
shared-host activity and cases with regressions must be reported alongside wins.
