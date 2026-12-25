# x86-64 SSE2 Zero-Call Float Rounding (`floor`/`ceil`/`trunc`/`round`/`roundTiesEven`), Multi-Width `mulQ15RoundSat`/`mulAddPairs`, and `bitReverse`

## 1. Scope & Motivation

1. **Eliminating 1,597 `PLT32` `libm` Calls & `56B..120B` Stack Frames in `baseline` (SSE2) Float Rounding**:
   - In HEAD (`19407d9`), on `-mcpu=baseline` (SSE2 without SSE4.1 `roundps`/`roundpd`), `Block.floor`, `Block.ceil`, `Block.trunc`, and `Block.round` (`src/ops.zig`) and the non-SSE4.1 fallback of `Block.roundTiesEven` (`src/ops/numeric.zig`) allocated `56B..120B` stack frames (`subq $0x38..$0x78, %rsp`), spilled XMM vectors to the stack, extracted each lane individually, and emitted **4 to 8 `callq floorf/ceilf/truncf/roundf/floor/ceil/trunc/round` `libm` calls per vector** (1,597 `R_X86_64_PLT32` relocations across the 115-export audit object).
2. **Vectorizing `Block.mulQ15RoundSat` and `Block.mulAddPairs` Across All Widths & x86 Profiles (`src/ops/integer.zig`)**:
   - In HEAD, `mulQ15RoundSat` only used `vpmulhrsw` when `D.N == 16 and llvm_avx2`. On `x86_64_v3`, `D.N == 8` (128-bit) and `D.N == 32, 64` widened to `i32` (`42 insns` for `i16x32`); on `x86_64_v2` (which has SSSE3 `pmulhrsw`), all widths widened to `i32` (`23 insns` for `i16x8`, `39 insns` for `i16x16`, `71 insns` for `i16x32`); on `baseline` (SSE2), all widths widened to `i32` (`34 insns` for `i16x8`, `62 insns` for `i16x16`, `118 insns` for `i16x32`).
   -Similarly, `mulAddPairs` only used `pmaddwd` when `D.N == 16 and llvm_avx2`, missing `D.N == 4, 8, 32, 64` and `SSE2`/`SSSE3`.
3. **Optimizing `Block.bitReverse` on `baseline` (SSE2) (`src/ops/bits_x86.zig`)**:
   - On `baseline` (SSE2 without SSSE3 `pshufb`), `@bitReverse` on `u32` and `u64` vectors emitted redundant multi-shift byte swaps alongside bit-reversal masks.

## 2. Design & Implementation

- **MXCSR-Independent, Zero-Call, Zero-Stack-Spill SSE2 Float Rounding (`src/ops/numeric_x86.zig`, 278 lines)**:
  - For `f32` (`|x| < 0x1p23`) and `f64` (`|x| < 0x1p52`), truncates toward zero independently of the thread's MXCSR rounding mode via `llvm.x86.sse2.cvttps2dq` (`f32x4 -> i32x4`) and `llvm.x86.sse2.cvttsd2si64` (`f64 -> i64`), then converts back via `@floatFromInt` (`cvtdq2ps` / `cvtsi2sdq`) with **0 `callq` instructions and 0 stack spills**.
  - Computes Sterbenz-exact adjustments for `.trunc`, `.floor` (`t + (in_v < t ? -1.0 : 0.0)`), `.ceil` (`t + (t < in_v ? 1.0 : 0.0)`), `.round` (`t + (0.5 <= mag - t ? 1.0 : 0.0)`), and `.ties_even` (`t + ((rem > 0.5) | ((rem == 0.5) & ((i_trunc & 1) != 0)) ? 1.0 : 0.0)`).
  - Applies a single-mask blend `keep = small_bits & abs_mask; (r & keep) | (v_bits & ~keep)` that simultaneously preserves the sign bit of `-0.0` (including `ceil(-0.5) == -0.0` and `floor(-0.0) == -0.0`), all large exact integers (`|x| >= 2^23` / `2^52`), `+-Inf`, and exact `qNaN`/`sNaN` payload bits.
- **Multi-Width `mulQ15RoundSat` & `mulAddPairs` (`src/ops/integer.zig`, 196 lines)**:
  - On `AVX2` (`N >= 16`) and `SSSE3` (`N >= 4`), `mulQ15RoundSat` chunks vectors into 16-lane (`llvm.x86.avx2.pmul.hr.sw`) or 8-lane (`llvm.x86.ssse3.pmul.hr.sw.128`, padding `N == 4`) operations with the `((a == -32768) & (b == -32768))` saturation correction.
  - On `SSE2` (`baseline`, `N >= 4`), `mulQ15RoundSat` stays entirely in 16-bit lanes using the identity:
    $$\text{mulQ15RoundSat}(a, b) = (\text{pmulhw}(a, b) +| \text{pmulhw}(a, b)) +| \text{pavgw}(\text{pmullw}(a, b) \gg 14, 0)$$
    cutting `q15_i16x8` from `34 -> 15` insns, `q15_i16x16` from `62 -> 25` insns, and `q15_i16x32` from `118 -> 45` insns.
  - `mulAddPairs` dispatches all `N >= 4` to `llvm.x86.avx2.pmadd.wd` (`N >= 16` on AVX2) or `llvm.x86.sse2.pmadd.wd` (`N >= 4` on SSE2/SSSE3/AVX2).
- **SSE2 `bitReverse` (`src/ops/bits_x86.zig`, 527 lines)**:
  - Combines byte-granularity `@bitReverse(@as(@Vector(bytes, u8), @bitCast(value)))` with `bits_x86.byteSwap(T, N, ...)` for 32/64-bit elements on SSE2.

## 3. Exhaustive $2^{32}$ Oracles, Strict 4-Profile ISA Audit & QEMU Guard Pages

- **Exhaustive $2^{32}$ Oracles**:
  - `roundChunkSse2` (`floor`, `ceil`, `trunc`, `round`, `roundTiesEven`) verified across all $2^{32} = 4,294,967,296$ `f32` bit patterns ($2.14 \times 10^{10}$ checks): **0 mismatches**.
  - SSE2 16-bit `mulQ15RoundSat` verified against the exact Q15 oracle across all $2^{32} = 4,294,967,296$ `(i16, i16)` pairs: **0 mismatches**.
- **Strict 4-Profile ISA & Relocation Audit (`isa_audit.x86.verify`)**:
  - `baseline`: 115 functions, 15,207 instructions, **0 `PLT32` relocations** (down from **1,597** in HEAD), **0 `callq` instructions**, features `{cmov, nopl, sse, sse2}` — **PASS**.
  - `x86_64_v2`: 115 functions, 4,805 instructions, **0 `PLT32` relocations**, features `{cmov, nopl, sse, sse2, sse4_1, ssse3}` — **PASS**.
  - `baseline+avx2+popcnt`: 117 functions, 2,741 instructions, **0 `PLT32` relocations**, features `{avx, avx2, cmov, nopl}` — **PASS**.
  - `x86_64_v3`: 117 functions, 2,737 instructions, **0 `PLT32` relocations**, features `{avx, avx2, cmov, movbe, nopl}` — **PASS**.
  - All 5 cross-profile negative checks rejected as expected.
- **QEMU Guard Pages (`tests/map_zip_guard_pages.zig`)**:
  - Verified under `qemu-x86_64-static` with `-cpu Haswell` (`x86_64_v3`), `-cpu Nehalem` (`x86_64_v2`), and `-cpu qemu64` (`baseline`) — **PASS**.

## 4. Matched 4-Core Benchmark Summary (`P: 6, 12` + `E: 18, 20` × `fwd`/`rev`, `len = 1024`)

24 raw CSV files across `baseline`, `x86_64_v2`, and `x86_64_v3` (`bestHW = min(hwy_clang, hwy_gcc)` per core):

| Profile | Highlighted Kernels (`HEAD / Cand`, `bestHW / Cand`, `Fearless / Cand`) | 20-Kernel 4C `HEAD / Cand` | 20-Kernel 4C `bestHW / Cand` | 20-Kernel 4C `Fearless / Cand` | 20-Kernel 4C `A/A` |
|---|---|---:|---:|---:|---:|
| `baseline` | `trunc_f32` **8.97x / 1.22x / 9.81x**, `tiesEven_f32` **8.94x / 0.65x* / 3.08x**, `round_f32` **7.82x / 1.96x / 6.60x**, `floor_f32` **7.67x / 0.89x* / 8.28x**, `ceil_f32` **7.41x / 0.90x* / 7.92x**, `tiesEven_f64` **4.26x / 0.39x* / 1.04x**, `floor_f64` **3.20x / 1.73x / 3.48x**, `ceil_f64` **3.10x / 1.74x / 3.27x**, `trunc_f64` **2.66x / 1.64x / 2.78x**, `round_f64` **2.57x / 2.05x / 2.33x**, `q15_i16x8/16/32` **2.94x / 2.33x / 3.07x**, **3.16x / 2.56x / 3.36x**, **2.91x / 2.52x / 2.72x**, `bitrev_u32/u64` **1.19x / 1.05x / 1.17x**, **1.32x / 1.05x / 1.29x** | **2.7048x** | **1.2933x** (Clang **1.3015x**, GCC **1.3572x**) | **3.7388x** | 0.9989x |
| `x86_64_v2` | `q15_i16x8` **2.51x / 1.01x / 2.25x**, `q15_i16x16` **3.03x / 1.28x / 2.81x**, `q15_i16x32` **3.00x / 0.95x / 2.32x** | **1.1624x** | **2.4659x** (Clang **2.4939x**, GCC **2.8864x**) | **1.4703x** | 0.9975x |
| `x86_64_v3` | `q15_i16x8` **2.08x / 0.97x / 2.24x**, `q15_i16x32` **3.80x / 1.47x / 3.15x** | **1.0813x** | **3.3619x** (Clang **3.5128x**, GCC **3.5008x**) | **1.5696x** | 0.9840x |

*\*Note on `baseline` `tiesEven` and `floor/ceil_f32`: Highway's SSE2 `hn::Round` uses `(v + copysign(2^23, v)) - copysign(2^23, v)`, which depends on the thread's MXCSR rounding mode, whereas Zev's `roundTiesEven` contract is strictly MXCSR-independent (`cvttps2dq`); Highway's SSE2 `hn::Floor(-0.0f)` returns `+0.0f`, whereas Zev preserves `-0.0f` via one `andps` mask.*

- Raw CSVs, benchmark summaries, and ISA audit JSON are archived in [float_round_q15_x86.tar.gz](float_round_q15_x86.tar.gz).
