# x86-64 `z.sumTree(f32 | f64)` Zero-Stack Register Tree Folding & `saturating_x86` Modularization

## 1. Scope & Motivation

1. **Eliminating `len in 2..7` Jump-Table / Recursion & `9..chunk-1` Stack-Frame STLF Stalls in `z.sumTree(f32 | f64)`**:
   - In HEAD (`2794de8`), `z.sumTree(T, src)` delegated `src.len <= 8` to `floatTree`, which emitted an indirect jump table (`jmpq *0x0(,%rax,8)`) for `len in 2..4` and allocated a 16B stack frame (`subq $0x10, %rsp`), spilled `%xmm0`, and made a recursive `callq floatTree` for `len in 5..7`.
   - For medium lengths (`9 <= src.len < chunk`, i.e., `9..255` for `f32` AVX and `9..63` for `f64` AVX / `f32` SSE2 / `f64` SSE2), `float_tree.sum` unconditionally allocated `var stack: [64]T = undefined` (`subq $0x108/%rsp` or `$0x208/%rsp`), pushed each binary remainder power-of-two block onto `stack[sp]`, and read them back in `foldStack`, incurring Store-to-Load Forwarding (STLF) stalls and stack-frame prologue/epilogue overhead even when zero full chunks were processed.
   - On `baseline` and `x86_64_v2` (SSE2), `reduce32F64Sse2` / `reduce64F64Sse2` executed 31 Port-5 `shufpd` uops per 32 elements (`pairAddF64_128`), bottlenecking SSE2 `f64` pairwise trees.
2. **Modularizing `src/reduce/saturating_x86.zig`**:
   - Split the 724-line `src/reduce/saturating_x86.zig` into `src/reduce/saturating_x86.zig` (401 lines, `u8 -> u8/u16/u32/u64` + shared SSE2/SSE4.1/AVX2 helpers + dispatch) and `src/reduce/saturating_x86_u16.zig` (346 lines, `u16 -> u16/u32/u64` AVX2 & SSE2/SSE4.1), preserving 100% identical instruction sequences across all 4 x86-64 ISA profiles.

## 2. Design & Key Improvements (`src/reduce/float_tree.zig`)

- **`sumShort0To8` Flat Register Tree (`0 <= src.len <= 8`)**:
  - Evaluates `0..8` elements directly in registers using `addPairAt`, `reduce4`, and `reduce8` with zero stack frame (`0B`), zero spills, zero indirect jump tables, and zero recursive calls.
  - Vectorizes `len == 8` `f32` on `baseline`/`x86_64_v2` via `pairAddF32_128` + `hsumF32x4` and `f64` via a 4-pair breadth-first `movsd` + memory-operand `addsd` tree.
- **`noinline fn foldRem` Right-to-Left Register Bit-Folding (`9 <= src.len < chunk`)**:
  - Walks backward from `end_ptr = src.ptr + src.len` inspecting bits `1, 2, 4, 8, 16, 32[, 64, 128]` of `rem`.
  - Uses IEEE-754 right-identity `var acc: T = -0.0` (`x + (-0.0) == x` for all IEEE-754 floats `x` under round-to-nearest-even, including `-0.0` and `+0.0`) with single-bit power-of-two fast returns (`if (rem == 16) return b;`, etc.), folding the entire remainder tree in `%xmm0` with **0 stack frame (`0B`)** and **0 stack memory reads/writes**.
- **Cold `noinline fn sumChunkedLong` (`src.len >= chunk`)**:
  - Isolates `var stack: [64]T = undefined` strictly to `src.len >= 256` (`f32` AVX) or `src.len >= 64` (`f64` AVX, `f32`/`f64` SSE2), folding any trailing `src.len & (chunk - 1)` via `foldRem`.
- **Breadth-First 16-Register SSE2 `f64` Pairwise Tree (`reduce16F64Sse2` / `reduce32F64Sse2` / `reduce64F64Sse2`)**:
  - Replaces 128-bit `shufpd` trees on SSE2 with breadth-first `movsd disp(%rdi), %xmm_i` + `addsd disp+8(%rdi), %xmm_i` across all 16 XMM registers (`p[0..16] -> q[0..8] -> r[0..4]`), cutting 32-element SSE2 `f64` reduction from 79 instructions (31 `shufpd` uops) to 47 instructions (**0 shuffle uops**, **0 `lea` instructions**).
- **Zero `vhaddps` / `vhaddpd`**:
  - All horizontal steps use single-uop `vshufps`/`shufps` + `vaddps`/`addps`.

## 3. Matched 4-Core Benchmark Verification (`P: 6, 12` + `E: 18, 20` × `fwd`/`rev`)

All 6 arms (`head_a`, `head_b`, `cand`, `hwy_clang` [Clang-21, Highway `cf2ce3b`], `hwy_gcc` [GCC-13, Highway `cf2ce3b`], `fs` [Fearless SIMD `a0fac97`]) were linked into the same ELF binaries (`bench_{v3,v2,base}_{fwd,rev}`), verified for bit-exactness before timing, and measured across 18 lengths (`2, 3, 4, 5, 6, 7, 8, 15, 16, 31, 32, 63, 64, 127, 255, 256, 1024, 16384`) on 4 pinned cores (24 raw CSV files, 864 rows, 108 profile×type×length cells).

### 18-Length 4-Core Geomean Summary (`bestHW = min(hwy_clang, hwy_gcc)` per core)

| Profile | Kernel | Lens | Losses vs HEAD | Losses vs `bestHW` | Losses vs Fearless | 4C `HEAD / Cand` | 4C `bestHW / Cand` | 4C `Hwy-Clang / Cand` | 4C `Hwy-GCC / Cand` | 4C `Fearless / Cand` | 4C `A/A` |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `x86_64_v3` | `sumTree_f32` | 18 | **0 / 18** | **0 / 18** | **0 / 18** | **1.2384x** | **1.5962x** | **2.0395x** | **1.7518x** | **1.9292x** | 1.0075x |
| `x86_64_v3` | `sumTree_f64` | 18 | **0 / 18** | **0 / 18** | **0 / 18** | **1.2112x** | **1.6520x** | **2.2119x** | **1.7444x** | **2.4736x** | 1.0019x |
| `x86_64_v2` | `sumTree_f32` | 18 | **0 / 18** | **0 / 18** | **0 / 18** | **1.1873x** | **1.4686x** | **1.7157x** | **1.5765x** | **1.8033x** | 0.9982x |
| `x86_64_v2` | `sumTree_f64` | 18 | **0 / 18** | **0 / 18** | **0 / 18** | **1.3782x** | **1.5549x** | **1.9935x** | **1.6128x** | **14.4791x** | 1.0011x |
| `baseline` | `sumTree_f32` | 18 | **0 / 18** | **0 / 18** | **0 / 18** | **1.2447x** | **1.4009x** | **1.4325x** | **1.5118x** | **1.7730x** | 1.0033x |
| `baseline` | `sumTree_f64` | 18 | **0 / 18** | **0 / 18** | **0 / 18** | **1.3884x** | **1.5690x** | **1.6848x** | **1.6061x** | **12.1543x** | 1.0015x |

- **108 / 108 cells** beat or tie HEAD (`>= 0.995x`), **108 / 108 cells** beat `bestHW`, and **108 / 108 cells** beat Fearless SIMD.
- Odd/short/medium lengths see up to **1.87x speedup vs HEAD** (`x86_64_v3` `sumTree_f64` `len = 15`: `5.16 ns -> 2.76 ns`, `len = 5`: `3.34 ns -> 1.86 ns`), and SSE2 `f64` long arrays (`len = 64..16384`) improve by **1.29x–1.54x vs HEAD** and **1.39x–2.46x vs Highway**.

## 4. Strict 4-Profile ISA Audit, 0-ULP Bit-Exactness & QEMU Guard Pages

- **Strict 4-Profile ISA Audit (`isa_audit.x86.verify`)**:
  - `baseline`: 16 functions, 2,479 instructions (`cmov, nopl, sse, sse2`) — **PASS**
  - `x86_64_v2`: 16 functions, 2,426 instructions (`cmov, nopl, sse, sse2, sse4_1`) — **PASS**
  - `baseline+avx2+popcnt`: 26 functions, 3,502 instructions (`avx, avx2, cmov, nopl`, zero BMI1/BMI2/FMA leakage) — **PASS**
  - `x86_64_v3`: 26 functions, 3,753 instructions (`avx, avx2, bmi2, cmov, nopl`) — **PASS**
  - All 5 cross-profile negative checks rejected as expected; `all_saturating_functions_identical: true` across all 4 profiles.
- **Bit-Exactness & QEMU Guard Pages**:
  - Exhaustive 0-ULP bit-for-bit verification of `z.sumTree(f32)` and `z.sumTree(f64)` against recursive `floatTree` across `len = 0..4098, 65535..65537`, `-0.0`, `+0.0`, subnormals, cancellation, `+-Inf`, `qNaN`, and `sNaN` (`Debug`, `ReleaseSafe`, `ReleaseFast` × `baseline`, `x86_64_v2`, `x86_64_v3`).
  - QEMU `Haswell` (`x86_64_v3`), `Nehalem` (`x86_64_v2`), and `qemu64` (`baseline`) `tests/reduce_guard_pages.zig` (`5/5` tests, leading and trailing `PROT_NONE` guard pages across `len = 0..515`) — **PASS**.
- Raw CSVs, benchmark summaries, and ISA audit JSON are archived in [float_tree_zero_stack_x86.tar.gz](float_tree_zero_stack_x86.tar.gz).
