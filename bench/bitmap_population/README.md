# Bitmap population: fresh baseline / zero-prefix candidate experiment

This is a **new, self-contained old/new experiment**, not a reconstruction of
missing temporary results and not a Highway comparison. No performance conclusion
follows from `--check-only`.

## Build and correctness only

From the repository root, on a Linux x86-64-v3 host. The rejected candidate is
**not** installed in production: extract the [screening archive](../../docs/evidence/archives.md) (`bitmap_population/screening.tar.gz`)
and pass its `snapshots/new/src/bitmap_window.zig` explicitly:

```sh
python3 -B bench/bitmap_population/build.py \
  --output /tmp/opencode/bitmap-population-fresh \
  --candidate /path/to/extracted/snapshots/new/src/bitmap_window.zig \
  --cxx g++-13
python3 -B -m unittest discover -s bench/bitmap_population -p test_summary.py
```

The output directory **must not exist**. `clang++-21` is the other supported C++
compiler. The script requires Zig 0.16 and always builds and runs `--check-only`
for both ELF layouts; it **never starts a timing run**. Each layout checks 780
rows: 130 inputs × two APIs × three slots. It also runs 66 CLI checks without
starting timers. Integer options reject signs, whitespace, fractions and overflow.
The original screening archive predates that CLI hardening; its normal positive
arguments and measured ELF files are retained unchanged.

Sources are frozen as follows:

* Old: every tracked `src/` file is extracted with
  `git show fb17aa02e3e9499851e031b8f94efedec3fc63f9:src/...`.
* New: the same files, replacing **only** `src/bitmap_window.zig` with its working
  tree contents read at the start of the build, or the explicit `--candidate`
  snapshot. Use `--repo` to locate the pinned Git baseline when running copied
  tools outside the repository. Dirty `reduce.zig`, new reduce modules, tests and
  other working-tree changes are not imported.
* The script rejects any library-source delta other than that one file. Wrapper
  source is identical; generated labels change only exported symbol names.

Both Zig objects use LLVM, `-OReleaseFast`,
`-target x86_64-linux-gnu -mcpu=x86_64_v3-fma-bmi-bmi2`, strict float mode, and
`-fno-lto`. C++ uses `-O3 -march=x86-64-v3 -mno-fma -mno-bmi -mno-bmi2`,
`-fno-fast-math -ffp-contract=off -fno-lto`. The same C++ objects are linked twice,
with just the order of `old.o` and `new.o` reversed. Executables are non-PIE;
actual addresses, not assumed link placement, identify and validate each layout.
The requested target flags are recorded, **not a whole-program ISA certification**:
for example, LLVM can render nonzero-input REP-BSF lowering as `tzcnt` despite
`-bmi`. Disassembly is retained for separate instruction review. Shared libc's
implementation selection is outside these object compiler flags.

Artifacts include:

* `snapshots/{old,new}/`: exact library and wrapper sources;
* `harness/`: the frozen experiment tools, including this README and summary;
* `objects/`, `bitmap-{old_new,new_old}`: objects and both final ELF files;
* `manifest.json`: source/object/ELF SHA-256, compiler versions, target, source
  delta, build host, working-tree status, symbol addresses and correctness status;
* `commands.json`: exact argument arrays, working directories, command status
  and stdout/stderr hashes, including every baseline `git show`;
* `artifacts/`: compiler/linker logs, `nm` and complete disassemblies;
* `checks/{old_new,new_old}.{csv,log}`: the complete untimed correctness matrix.

## Contract, matrix and boundaries

`population` calls internal `Window.population` on a valid window constructed
from the driver inputs; it does **not** include `Window.checked` bounds checking.
`compress_u32` calls the public `zev.compressBitmapInto(u32, ...)`, including its
usual bounds, population, capacity and overlap checks. Source and destination are
disjoint and the public destination capacity is `n` elements.

All wrappers have the same seven-argument scalar C ABI. Every timed slot passes
through the **same noinline indirect-call loop** in `timing.cc`; no LTO or direct
specialization is used. `aa` is an intentional alias of the **exact old symbol**,
not a candidate and not an independently compiled implementation. It diagnoses
sampling-order/cache/noise, not independent code-placement noise.

The fixed Cartesian matrix is:

* `n` bits: `1,63,511,1023,1031,1032,1033,2056,2057,2073,4096,32768,1048579`;
* bit offsets: `0,7`;
* bitmap pointer: **byte offset 1 from a 64-byte-aligned allocation** for every
  input. The u32 source/destination retain their required element alignment;
* patterns: `null`, `full`, deterministic SplitMix64 `random`, `zero_prefix`
  (first `floor(3*n/4)` logical bits zero, remainder random), and
  `zero_first_word` (first eight interior bytes zero, all remaining bytes random).
  Interior excludes the separately counted first and last bytes. For windows
  with fewer than eight interior bytes, only the existing interior is zeroed.
  Unused head/tail bits retain seeded random values and must be ignored.

A volatile scalar **one-bit-at-a-time oracle** determines both population and
stable compressed contents independently of Zig. Before each timed sample, a
separate call is validated, the output is reset, then the timer runs. **Every timed
iteration checks its return against the oracle** and contributes to the return
checksum. Before and after timing, compression checks every output element,
16-word guards on each side, the entire unwritten suffix, source/bitmap
immutability, and a volatile content checksum. Population checks that output
remains untouched. These sentinels are not a replacement for guard-page tests.

## Timing — explicit later step, not part of the build

Run only after other tests/builds are idle. Choose a permitted CPU ID (especially
identify P/E core types on hybrid hosts), then sample serially. Building above
does not execute any timing command.

For the explicitly authorized **one-shot screening** on this host (CPU4/P and
CPU24/E, two layouts, exactly one process per pair, 12 rounds), run instead:

```sh
python3 -B /tmp/opencode/bitmap-population-fresh/harness/screen.py \
  /tmp/opencode/bitmap-population-fresh
```

This opt-in command refuses an existing `screening/` directory, checks ELF hashes,
never retries, records every command/exit status and retains partial failed CSVs.
It saves CPU topology, raw CSVs, separate A/A statistics, `summary.csv`, and a
`SCREENING.md` report by kind/pattern/length, including all worst regressions.
This is not a formal admission run. `report.py` is also read-only and can print
that Markdown report from an existing screening summary.

For a separate later multi-process experiment (not the one-shot screening), the
following example is for the owner of that new measurement run:

```sh
OUT=/tmp/opencode/bitmap-population-fresh
CPU=4  # replace with an available, identified CPU
mkdir "$OUT/raw"
for p in 0 1 2 3; do
  if [ $((p % 2)) -eq 0 ]; then layouts="old_new new_old"; else layouts="new_old old_new"; fi
  for layout in $layouts; do
    taskset -c "$CPU" "$OUT/bitmap-$layout" --rounds 12 --work 8388608 \
      > "$OUT/raw/cpu-$CPU-$layout-p$p.csv" \
      2> "$OUT/raw/cpu-$CPU-$layout-p$p.log"
  done
done
python3 -B "$OUT/harness/summarize.py" --rounds 12 "$OUT"/raw/*.csv \
  > "$OUT/summary.csv"
```

The executable refuses timing unless affinity contains exactly one CPU, and
checks for migration. `--rounds` must be a positive multiple of six. The six slot
orders are `old,aa,new`; `aa,new,old`; `new,old,aa`; `new,aa,old`; `aa,old,new`;
`old,new,aa`. Iterations are fixed per case and equal for all slots/rounds:
`clamp(work / bitmap_bytes, 8, 2000000)` for population, or
`clamp(work / n, 8, 2000000)` for compression. There is no timer-based calibration.

CSV retains all rounds, positions, counts, checksums, addresses and iterations.
The summary opens inputs **read-only**, validates the complete matrix and balanced
rounds, and writes only CSV to stdout. Supplying `--rounds` also detects missing
whole six-round blocks. No check-only rows can enter a performance summary.
For each round it computes `min(old,aa)/new`, then takes the median within each
process and the median across processes. Layouts and CPUs remain separate. A
ratio above one favors new. `old/aa` is reported separately as an **A/A noise
ratio**; A/A is never mistaken for another candidate. Reported process ranges are
not confidence intervals. Tiny-case indirect-call/return-check overhead is part
of all measurements; these results do not isolate instruction latency.

Keep the manifest, source snapshots, object/ELF files, exact command records,
raw CSV/logs and summary together when archiving the final measurement. Record
CPU/core identity, host load/power conditions and runtime commands alongside them.
