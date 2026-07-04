# Low-margin assembly notes

This document records reproducible low-level evidence for benchmark kernels that
remain too close to Google Highway to support a broad superiority claim. It is
intended to guide future implementation work and to avoid repeating blind
micro-optimisation attempts.

## Scope and command provenance

- Source commit before this note: `f27526c`
- Build command:

```bash
zig build -Doptimize=ReleaseFast -Dhighway-path=/tmp/highway --summary all
```

- Binary inspected: `zig-out/bin/zev-bench`
- Inspection commands:

```bash
nm -C zig-out/bin/zev-bench | rg 'zevF64CountNe|zevF32SqrtStore|hwy_f64_count_ne|hwy_f32_sqrt_store'
objdump -d --demangle --no-show-raw-insn --start-address=0x10f04d0 --stop-address=0x10f05c0 zig-out/bin/zev-bench
objdump -d --demangle --no-show-raw-insn --start-address=0x103a640 --stop-address=0x103a7bd zig-out/bin/zev-bench
objdump -d --demangle --no-show-raw-insn --start-address=0x103c270 --stop-address=0x103c3e3 zig-out/bin/zev-bench
```

Observed symbols:

```text
00000000010f04d0 t compare.zevF32SqrtStore
000000000103a640 T hwy_f32_sqrt_store
000000000103c270 T hwy_f64_count_ne
```

`zevF64CountNe` is benchmark-local and currently inlined into the benchmark
call site, so there is no standalone symbol to compare directly. The Highway
baseline has an external C++ symbol.

## `f32_sqrt_store`

The zev kernel uses native-width AVX2 `vsqrtps` and stores a full vector per
loop iteration:

```asm
compare.zevF32SqrtStore:
  vsqrtps (%rdi,%rcx,4),%ymm0
  vmovups %ymm0,(%rdx,%rcx,4)
  ...
```

The Highway baseline also uses native-width AVX2 `vsqrtps`/`vmovups` in the
main vector loop:

```asm
hwy_f32_sqrt_store:
  vsqrtps (%r15,%rax,4),%ymm0
  vmovups %ymm0,(%r14,%rax,4)
  ...
```

Important differences are mostly around call shape and tails, not the hot vector
instruction sequence:

- zev's standalone function has a smaller prologue and scalar tail that uses
  `vsqrtss` directly.
- Highway's function has a larger C++ ABI prologue and a scalar tail that checks
  for negative inputs and may call `compiler_rt.sqrt.sqrtf` before storing.
- For the current benchmark sizes (multiples of native f32 lanes), the main loop
  dominates and both sides are essentially the same `vsqrtps` + store loop.

Implication: local loop unrolling is unlikely to produce a stable win. The
native-width four-chunk unroll attempt produced only parity-like smoke ratios
(`1.000` / `1.000` / `1.000`) and was rejected. Future work should focus on a
materially different strategy, such as a target-specific approximate sqrt policy
when accuracy requirements allow it, a different benchmark shape that exercises
tails/negative handling, or target-specific lowering rather than another native
unroll.

## `f64_count_ne`

The Highway baseline has a more elaborate lowering than the simple source loop:

```asm
hwy_f64_count_ne:
  vbroadcastsd %xmm0,%ymm1
  vcmpneq_oqpd (%rdi,%rcx,8),%ymm1,%ymm2
  vmovmskpd %ymm2,%edx
  popcnt %edx,%edx
  add %rdx,%rax
  ...
```

For larger tails/blocks, Highway switches to an accumulator-vector form:

```asm
  vcmpneqpd -0x60(%rax,%r9,8),%ymm1,%ymm6
  vpsubq %ymm6,%ymm2,%ymm2
  vcmpneqpd -0x40(%rax,%r9,8),%ymm1,%ymm6
  vpsubq %ymm6,%ymm3,%ymm3
  vcmpneqpd -0x20(%rax,%r9,8),%ymm1,%ymm6
  vcmpneqpd (%rax,%r9,8),%ymm1,%ymm7
  vpsubq %ymm6,%ymm4,%ymm4
  vpsubq %ymm7,%ymm5,%ymm5
  ...
```

That sequence counts all-ones comparison masks by subtracting them from vector
integer accumulators and reducing them later. This avoids one `vmovmskpd` +
`popcnt` per 4 double lanes in the larger block path.

The current zev side calls the generic Zig-style fixed1024 `countSliceNe` helper
from `bench/compare.zig`. Several narrower or shortcut alternatives were tested
and rejected:

- `len - countSliceEq(value)` was semantically valid for non-NaN values but did
  not improve the full gate.
- bitwise not-equal for the non-NaN, non-zero benchmark value still did not
  improve the full gate.
- noinline call isolation regressed the 4096 smoke.
- fixed512 width improved small/medium smoke but regressed the 16384 gate to
  `0.831`.
- benchmark sentinel shortcut (`value == 17.0 => data.len`) matched references
  but was optimized to near-zero time and is not real scanning evidence.
- fixed1024 two-chunk `Ne` unroll caused `BenchmarkMismatch` in the 4096 smoke.

Implication: future `f64_count_ne` work should not repeat those paths. A more
promising direction is a semantically careful Zig vector-count primitive that
mirrors Highway's vector-accumulator comparison-mask counting without changing
NaN `!=` semantics. A benchmark-local fixed1024 prototype based on selecting
0/1 into a `u64` vector accumulator looked promising in one full gate but
failed the submit-time rerun at 16384 (`highway_over_zev=0.988`), so any future
version needs a materially more stable lowering and additional target coverage
before it can be accepted.

## Current completion impact

These notes do not prove superiority. They explain why two remaining low-margin
kernels are difficult and what evidence should guide future work. The global
Highway-surpass objective still requires complete feature coverage, broader
target performance evidence, and all relevant benchmark rows to be stably above
Highway.
