# Bounded u8/u16 saturating sum: auditable real-Highway comparison

Repository harness for the selected **widetail** candidate (including its
compile-time type/range assertions), compared to a `git archive` baseline.
The driver, Highway implementation and ABI preserve the exploratory harness's
shared timer. Published correctness and performance results are tracked in
[`docs/evidence/saturating_vectors.md`](../../docs/evidence/saturating_vectors.md).

This compares the listed **full-scan implementations**, not all possible
saturating algorithms. In particular, it excludes otherwise legal
data-dependent saturation early exits. Do not describe its winner as an
industry-wide optimum, especially on the quickly saturating random pattern.

## Reproduce the formal matrix

Run these commands **serially**, from the repository root, after candidate
functional validation. Each output directory must be new:

```sh
python3 -B tools/benchmark_saturating.py --highway /home/passchaos/Work/highway \
  --cxx clang++-21 --cpus 4,24 --processes 3 --rounds 16 \
  --baseline-ref bd0447e --output /tmp/opencode/saturating-formal-clang
python3 -B tools/benchmark_saturating.py --highway /home/passchaos/Work/highway \
  --cxx g++ --cpus 4,24 --processes 3 --rounds 16 \
  --baseline-ref bd0447e --output /tmp/opencode/saturating-formal-gcc
```

Each compiler runs 2 layouts × 2 CPUs × 3 independent processes = **12
processes**, each with 16 rounds per type/pattern/length (24 processes total).
Every compiler's complete build finishes before its first timing process.
This tool's timing processes never overlap. Affinity uses `taskset`; frequency
is not locked and the host is not reserved exclusively. The tool does not monitor
all unrelated workloads: avoid known concurrent builds and retain any observed
host activity rather than claiming system-wide isolation from affinity alone.
`--build-only` creates the complete build and metadata without calling a timer.
The tool requires available unique CPUs and a positive multiple of 16 rounds.
The `selected` label records the intended candidate, not an automatic proof of
its implementation; the frozen source hashes identify the actual candidate.
For follow-up experiments, set both `--baseline-ref <published-commit>` and
`--candidate-label <name>` explicitly; the historical defaults are `bd0447e`
and `widetail`. Labels are 1–64 lowercase letters, digits, underscores or
hyphens, starting with a letter; they do not change the measurement protocol.

Before compilation the tool freezes all files under `src` and `bench/saturating`
(except Python bytecode caches), plus `tools/benchmark_saturating.py`, in
`candidate/`. It verifies both sides of each copy. Baseline sources come solely
from `git archive <resolved bd0447e commit> src`, retained as `baseline.tar`.
No live repository source is used during compilation after that snapshot.
Every Zig module (bridge, old, candidate) explicitly gets `-O ReleaseFast
-mcpu=x86_64_v3`; the bridge uses `-fllvm`.

C++ flags are:

```
-std=c++17 -O3 -march=x86-64-v3 -DNDEBUG
-DHWY_DISABLE_PCLMUL_AES -DHWY_COMPILE_ONLY_STATIC
-fno-lto -fcf-protection=none -Wall -Wextra -Werror
```

Linking additionally uses `-no-pie`. Both layouts reuse exactly the same objects
and timer. `primary` links `driver.o, highway.o, bridge.o`; `reversed` links
`bridge.o, highway.o, driver.o`. The bridge function order is **not** rewritten.
Inspect `build/{primary,reversed}.asm` and `.symbols` for linked code placement.

`--highway` must point to the real upstream checkout at exact HEAD
`cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`, clean **including untracked files**;
the tool checks it both before and after compilation. `highway.cc` includes
`hwy/highway.h`, with no API emulation or intrinsic replacement. The translation
unit asserts `HWY_TARGET == HWY_STATIC_TARGET == HWY_AVX2`, 32 u8 lanes and 16 u16
lanes. These operations are header-only. Disabling PCLMUL/AES matches the fixed
x86-64-v3 target selection; there is no runtime target dispatch.

`metadata.json` records the complete CPU/layout/process/round matrix, fixed
length/type/pattern/slot protocol, selected candidate, baseline/Highway commits,
compiler versions, CPU information, repository status, and SHA-256 identities
for frozen source, archived baseline, build artifacts, commands and raw CSVs.
`commands.json` records exact argument vectors. Raw CSVs live in `raw/`, combined
stdout/stderr correctness logs in `logs/`, and the report in `summary.txt`.
The ordinary driver entry point is `build/primary [rounds=16] [output.csv]`.
`build/primary --check-only` is a separate sole argument: it returns before CSV
creation, timed input generation, or any call to `measure`.

Recheck an existing output using its **frozen** summarizer and retained identities:

```sh
python3 -B /tmp/opencode/saturating-formal-clang/candidate/bench/saturating/summarize.py \
  /tmp/opencode/saturating-formal-clang/raw
python3 -B -m unittest discover -s bench/saturating -p 'test_*.py'
python3 -B -O -m unittest discover -s bench/saturating -p 'test_*.py'
```

The summarizer rejects missing/extra CPU/layout/process files, inconsistent
metadata, missing identity files or hash mismatches, altered headers, missing or
extra type/pattern/length cells, duplicate/missing/out-of-order rounds, incorrect
rotation/iteration counts, and nonfinite/nonpositive timings. Keep the entire
output directory, not only `raw/`, to allow identity validation.

For each process and cell it computes every round's `min(old,aa)/new`,
`min(sat1,sat2,sat4,wide1,wide4)/new`, separate saturated/wide minima, each Highway
slot/new, and old/aa. It takes the median **within that process**, then the median
of those medians **across processes**, retaining CPU/layout/type/pattern/length
as separate conditions. Ratios >1 favor new Zev. Absolute times are independently
aggregated; ratios are not ratios of aggregated times. Length-group geometric
means are descriptive only, not additional pooled measurements.

## ABI and eight sample slots

All declarations are in `api.h`, with C linkage and `size_t` element counts.
The signatures are `uint8_t name(const uint8_t*, size_t)` and
`uint16_t name(const uint16_t*, size_t)` respectively. The input must contain
`n` readable, element-aligned elements; unaligned SIMD addresses are supported
by Highway `LoadU`. Benchmark scope is **0 <= n <= 65537**. Empty input returns
zero; otherwise the result is `min(mathematical unsigned sum, max(element))`.

| Slot/order digit | CSV time field | C ABI target (suffix is u8 or u16) |
|---|---|---|
| 0 | old_ns | old_SUFFIX, supplied by bridge |
| 1 | aa_ns | exactly the same old_SUFFIX function address |
| 2 | new_ns | new_SUFFIX, supplied by bridge |
| 3 | sat1_ns | sat_hwy1_SUFFIX |
| 4 | sat2_ns | sat_hwy2_SUFFIX |
| 5 | sat4_ns | sat_hwy4_SUFFIX |
| 6 | wide1_ns | wide_hwy1_SUFFIX |
| 7 | wide4_ns | wide_hwy4_SUFFIX |

### sat-hwy1/2/4

A single template has 1, 2, or 4 independent same-width lane accumulators using
Highway `SaturatedAdd`. Complete blocks use `LoadU`; remaining complete vectors
accumulate into a0. Two-way combine uses `SaturatedAdd`; four-way combine is
balanced `(a0 +sat a1) +sat (a2 +sat a3)`, not a serial chain.
There is one final horizontal reduction:

* u8: `SumsOf8` produces four u64 sums, followed by `ReduceSum` over u64.
* u16: `SumsOf2` produces eight u32 sums, followed by `ReduceSum` over u32.
  The entire reduced lane total is <= `16 * 65535 = 1,048,560`, so it cannot
  overflow u32. **Do not reduce directly in u16.**

The horizontal result is promoted/stored in u64, the remaining <32 u8 or <16 u16
scalar elements are added, and the result is clamped to the destination maximum.
For nonnegative integers, clipping partial lane sums and their combines to the
same final cap cannot change the final clipped total. No saturation-dependent
early return or early loop exit is used; all input elements are consumed.

### wide-hwy1/4 — benchmark-only bound, not a general algorithm

Every full input block is widened first: u8 `SumsOf8` or u16 `SumsOf4` both
produce four u64 lane sums. These feed 1 or 4 independent u64 accumulators using
Highway `Add`; four-way combine is balanced. One final u64 `ReduceSum`, scalar
tail, and final clamp finish the operation. No intermediate saturation or
data-dependent early exit is used.

The validity proof is **only for this benchmark's n <= 65537**:

```
sum <= 65537 * 65535 = 4,294,967,295 < 2^64
```

All inputs are nonnegative, so each partial/lane/combine/reduction/tail sum is
bounded by this total. u64 cannot overflow here. This is **not** an
arbitrary-length public saturating-sum algorithm; there is no length guard or
unbounded-input overflow protection in these benchmark ABI functions.
The bound is documented in the public benchmark header and implementation.

The compiler is allowed normal `-O3` transformations, unrolling and scalar-tail
auto-vectorization. Stream counts describe the explicit independent Highway
accumulators, not a promise to suppress every optimizer transformation.

## Correctness outside timing

Each type covers 5 patterns × 142 distinct lengths × 8 element offsets × 8 slots
= **45,440 exact comparisons**, or **90,880 total**:

* `zero`: all zero.
* `max`: every element is the type maximum.
* `max1`: alternating maximum and one, beginning with maximum at storage[0].
* `highbit`: every element is `1 << (bits - 1)`.
* `fullrandom`: xorshift64, truncating low bits to the element width;
  seed `0xc381b715ab314915` reset for each pattern/type.

Lengths are every integer 0..129, union the long-length list below (duplicates
removed). Offsets 0..7 are elements, not bytes. Both storage arrays are
`alignas(64)` and contain `65537 + 8` elements. This validates alignment/tail
values but is not a protected-page out-of-bounds-read test.

The independent noinline oracle reads through a volatile scalar pointer,
accumulates the **entire** array in uint64_t without intermediate saturation,
then applies `min(max(T))` after the loop. The bound above proves its safety.
Every implementation result is compared directly before an order-sensitive
unsigned-wrapping checksum is updated. Actual and oracle checksums must also
match; failures exit nonzero with type/implementation/pattern/length/offset.

Each formal process reruns these correctness checks and records the verified
actual/expected checksums in its own log. A check-only invocation must end with
`full_correctness_check_count=90880` and
`check-only passed; timer not called; no CSV created`. Historical scratch-build
checksums are not substituted for validation of the newly built candidate.

## Timing protocol

**Protocol change from the previous benchmark round:** this driver's common
per-type timed loop accumulates a checksum on **every iteration**, identically
for all eight slots. Preserve this timer unchanged across both layouts and
compilers. Its absolute times include that overhead and must not be directly
pooled with a previous timer that did not include the same checksum work.

Based on the repository's `bench/wrapping/driver.cc`:

* Exactly one `[[gnu::noinline]] measure<T>` per type, shared by all eight slots.
  Opaque function-pointer inline assembly plus no LTO keeps an indirect call;
  each result escapes through inline assembly. Inspect each compiler's linked
  disassembly for the two type instantiations, an indirect call inside each
  loop, and two `steady_clock::now` calls surrounding each loop; do not assume
  the compiler chooses a particular register for that call.
* Every slot includes the identical u64 checksum accumulation inside its timed
  loop. The returned checksum is compared against `expected * iterations`
  **after** the end clock read. It cannot overflow: iterations <= 131072 and
  each result <= 65535. Allocation, checks, input filling and CSV I/O are all
  outside timing. This shared checksum/indirect-call overhead is part of the
  reported time, not subtracted or presented as kernel-only latency.
* An extra opaque correctness call runs immediately before every timed sample.
  Both the immediate checks and per-sample returned checksums feed verified
  aggregate stderr checksums after timing.
* `iterations = max(16, 131072 / (n + 1))`; reported values are nanoseconds per
  call. Inputs are reused (warm/hot-cache protocol); there is no cold-cache claim,
  frequency locking, timer-overhead subtraction, or separate warmup phase. The
  Python tool supplies CPU affinity externally.
* Storage is 64-byte aligned, timed data starts at element offset 1: u8 is
  1 mod 64, u16 is 2 mod 64. All slots for a case use the same data and address.
* Round `r` uses rotation `(r / 2) % 8`; odd rounds reverse the preceding even
  round's order. A full 16-round cycle places every slot in every position
  exactly twice. This property was independently checked without executing any
  timer. Default rounds = 16; rounds and the order digits are zero-based.

Three deterministic timed input patterns:

1. `zero`: all zero, never saturates.
2. `sparse1`: one at data indices 0, 1024, 2048, ...; zero elsewhere. Maximum
   total is 65, so **neither u8 nor u16 ever saturates** at the tested lengths.
3. `fullrandom`: xorshift64 with seed `0x7a539df106ec2b85`, truncated to each
   element width; buffer is generated before applying offset 1. For this seed,
   u8 first saturates at prefix length 2, u16 at prefix length 4. Thus long
   inputs saturate, but empty/tiny inputs are not falsely described as saturated.

Every type/pattern uses all 0..33, then exactly:

```
63/64/65, 127/128/129, 255/256/257, 1023/1024/1025,
8191/8192/8193, 65535/65536/65537
```

This is 52 lengths. The exact CSV header is:

```
type,pattern,length,round,iterations,order,old_ns,aa_ns,new_ns,sat1_ns,sat2_ns,sat4_ns,wide1_ns,wide4_ns
```

Times are always stored by slot regardless of execution order; `order` is eight
slot digits (e.g. `01234567`, `76543210`). A 16-round run would contain 4,992 data
rows. No such run was performed; correctness and assembly findings alone imply
**no performance conclusion**.
