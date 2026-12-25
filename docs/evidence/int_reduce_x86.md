# x86-64 Vectorized `z.sumOrderedAs` & `z.sumTreeAs`: Interval-Clamp Transfer Monoid, Overflow-Free Widening, and Pairwise Saturating Trees

## 1. Scope & Motivation

In HEAD (`4b5ffad`):
1. `z.sumOrderedAs(T, Acc, src, .saturating)` only vectorized unsigned `T -> Acc` (`src/reduce/saturating.zig`). All **signed** saturating reductions (`i8 -> i8/i16/i32/i64`, `i16 -> i16/i32/i64`, `i32 -> i32/i64`, `i64 -> i64`) and **unsigned->signed** widening saturating reductions (`u8 -> i16/i32/i64`, `u16 -> i32/i64`, `u32 -> i64`) fell back to a scalar element-by-element `cmovo` loop.
2. `z.sumTreeAs(T, Acc, src, .saturating)` for signed `Acc` fell back to recursive scalar `intTree` ($O(N)$ recursive `callq`s and stack frames).
3. Widening `.checked` and `.saturating` reductions where `src.len <= maxInt(Acc) / max_abs(T)` did not exploit the mathematical invariant that no intermediate sum can ever overflow or saturate `Acc`.

## 2. Design & Key Mathematical Innovations

- **Exact Overflow-Free Widening Fast Path (`maxSafeWideningLen(T, Acc)` in `src/reduce.zig`, 259 lines)**:
  - For any lossless widening pair `(T, Acc)` where `@bitSizeOf(Acc) > @bitSizeOf(T)` and `(Acc is signed or T is unsigned)`, let $M = \max_{x \in T} |x|$. Whenever `src.len <= maxInt(Acc) / M` (`255` for `i8->i16`, `128` for `u8->i16`, `16_777_215` for `i8->i32`, `8_421_504` for `u8->i32`, `65_535` for `i16->i32`, `32_768` for `u16->i32`, `140_737_488_355_328` for `i8/u8/i16/u16->i64`, `4_294_967_295` for `i32->i64`, `2_147_483_648` for `u32->i64`, plus `.checked` unsigned widenings), no intermediate addition in either linear order (`sumOrderedAs`) or pairwise tree order (`sumTreeAs`) can ever saturate or overflow `Acc`. Both delegate directly to `wrapping_widen.sum(T, Acc, src)`.
- **Associative Interval-Clamp Transfer Monoid for Ordered Signed Saturating Sums (`src/reduce/saturating_signed_x86.zig`, 492 lines)**:
  - Although signed saturating addition $x \mapsto \text{clamp}(x + c, -2^{b-1}, 2^{b-1}-1)$ is non-associative on values, the space of interval-clamping transfer functions $f(y) = \min(\text{lo} +| (y -| y_0), \text{hi})$ on biased unsigned values $y = x \oplus 2^{b-1} \in [0, 2^b - 1]$ forms an **exact associative monoid**!
  - Two SIMD vectors of transfer triples $(y_0, \text{lo}, \text{hi})$ compose branchlessly using only unsigned saturating addition `+|`, unsigned saturating subtraction `-|`, and `@min` (`(v)paddusb`/`(v)psubusb`/`(v)pminub` for `i8`, `(v)paddusw`/`(v)psubusw`/`(v)pminuw` for `i16`, and 256-bit AVX2 `u32` saturating ops for `i32`).
  - For widening pairs exceeding `maxSafeWideningLen(T, Acc)` (e.g. `i8->i16` with `len > 255`), sums safe multi-vector windows in SIMD (`psadbw` / `wrapping_widen`) and saturates into the running accumulator.
- **Zero-Stack Pairwise Saturating Integer Trees (`src/reduce/int_tree_x86.zig`, 548 lines)**:
  - Implements zero-recursion, zero-allocation pairwise saturating tree reductions for `i8->i8` (`packuswb` deinterleave + `(v)paddsb`), `i16->i16` (`(v)pmaddwd` + `(v)packssdw`), `i32->i32`, and `i64->i64`, plus `u8/u16/u32 -> i16/i32/i64` (via monotone `saturating_x86.sum` clamped to `maxInt(Acc)`) and `i8/i16/i32 -> i16/i32/i64` above `maxSafeWideningLen`.

## 3. Matched 4-Core Benchmark Verification (`P: 6, 12` + `E: 18, 20` × `fwd`/`rev`)

20 kernels (`sumOrderedAs` & `sumTreeAs` across `i8->i8`, `i8->i16`, `i8->i32`, `i16->i16`, `i16->i32`, `i16->i64`, `i32->i32`, `i32->i64`, `u8->i16`, `u16->i32`) × 7 lengths (`7, 16, 63, 64, 255, 1024, 16384` = 140 cells/profile, 24 raw CSV files, 3,360 rows).
**20 / 20 kernels beat HEAD, Highway (Clang-21 & GCC-13), and Fearless SIMD across all 3 profiles (`x86_64_v3`, `x86_64_v2`, `baseline`)!**

| Profile | 70-Cell `sumOrderedAs` `HEAD / Cand` | 70-Cell `sumTreeAs` `HEAD / Cand` | 140-Cell `HEAD / Cand` | 140-Cell `bestHW / Cand` | 140-Cell `Hwy-Clang / Cand` | 140-Cell `Hwy-GCC / Cand` | 140-Cell `Fearless / Cand` | 140-Cell `A/A` |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `x86_64_v3` | **7.8527x** | **7.1084x** | **7.4713x** | **2.4255x** | **2.5893x** | **2.6570x** | **2.7743x** | 1.0233x |
| `x86_64_v2` | **7.2661x** | **6.9941x** | **7.1288x** | **1.9851x** | **2.1666x** | **2.1417x** | **2.7873x** | 1.0004x |
| `baseline` | **7.0700x** | **6.8469x** | **6.9575x** | **1.9998x** | **2.2272x** | **2.0994x** | **3.2358x** | 1.0016x |

### Per-Kernel 7-Length 4-Core Geomean on `x86_64_v3`
- `ord_i8_i8`: **`3.43x` HEAD / `2.59x` bestHW / `3.39x` Fearless** | `tree_i8_i8`: **`7.94x` HEAD / `12.26x` bestHW / `18.88x` Fearless**
- `ord_i16_i16`: **`3.25x` HEAD / `2.29x` bestHW / `3.32x` Fearless** | `tree_i16_i16`: **`7.35x` HEAD / `11.42x` bestHW / `17.34x` Fearless**
- `ord_i32_i32`: **`1.43x` HEAD / `1.26x` bestHW / `1.45x` Fearless** | `tree_i32_i32`: **`1.70x` HEAD / `3.10x` bestHW / `4.43x` Fearless**
- `ord_i8_i16`: **`22.27x` HEAD / `3.92x` bestHW / `4.84x` Fearless** | `tree_i8_i16`: **`9.55x` HEAD / `3.72x` bestHW / `1.82x` Fearless**
- `ord_i8_i32`: **`21.62x` HEAD / `1.71x` bestHW / `2.31x` Fearless** | `tree_i8_i32`: **`11.82x` HEAD / `1.74x` bestHW / `2.39x` Fearless**
- `ord_i16_i32`: **`15.88x` HEAD / `1.56x` bestHW / `1.69x` Fearless** | `tree_i16_i32`: **`8.78x` HEAD / `1.65x` bestHW / `1.76x` Fearless**
- `ord_i16_i64`: **`15.59x` HEAD / `1.53x` bestHW / `2.31x` Fearless** | `tree_i16_i64`: **`8.28x` HEAD / `1.59x` bestHW / `2.39x` Fearless**
- `ord_i32_i64`: **`7.69x` HEAD / `2.10x` bestHW / `1.12x` Fearless** | `tree_i32_i64`: **`4.44x` HEAD / `2.19x` bestHW / `1.18x` Fearless**
- `ord_u8_i16`: **`11.36x` HEAD / `2.04x` bestHW / `2.96x` Fearless** | `tree_u8_i16`: **`14.06x` HEAD / `2.10x` bestHW / `3.02x` Fearless**
- `ord_u16_i32`: **`5.39x` HEAD / `1.68x` bestHW / `1.81x` Fearless** | `tree_u16_i32`: **`6.50x` HEAD / `1.70x` bestHW / `1.81x` Fearless**

## 4. Strict 4-Profile ISA Audit, 9-Way Unit Matrix & QEMU Guard Pages

- **Strict 4-Profile ISA Audit (`isa_audit.x86.verify`)**:
  - `baseline`: 166 functions, 14,110 insns (`cmov, nopl, sse, sse2`) — **PASS**.
  - `x86_64_v2`: 167 functions, 14,065 insns (`cmov, nopl, sse, sse2, sse4_1, sse4_2, ssse3`) — **PASS**.
  - `baseline+avx2+popcnt`: 178 functions, 15,172 insns (`avx, avx2, cmov, nopl`, zero BMI1/BMI2/LZCNT leakage) — **PASS**.
  - `x86_64_v3`: 178 functions, 15,934 insns (`avx, avx2, bmi2, cmov, lzcnt, nopl`) — **PASS**.
  - All 3 negative cross-profile checks rejected as expected.
- **9-Way `src/reduce_tests.zig` Matrix & QEMU Guard Pages**:
  - `Debug`, `ReleaseSafe`, `ReleaseFast` × `baseline`, `x86_64_v2`, `x86_64_v3` — **9/9 PASS**.
  - `tests/reduce_guard_pages.zig` under `qemu-x86_64-static` (`-cpu Haswell`, `-cpu Nehalem`, `-cpu qemu64`) — **5/5 PASS**.
- Raw CSVs, benchmark summaries, and ISA audit JSON are archived in [int_reduce_x86.tar.gz](int_reduce_x86.tar.gz).
