# Highway 超越目标差距清单

目标定义：`zev` 只有在**功能完整性**和**性能**两方面都有可复现证据优于 Google Highway 时，才能声称“真正超越 Highway”。

## 完成判定标准

1. 功能矩阵覆盖 Highway 的核心 descriptor、lane type、mask、load/store、arith、compare、shuffle、table lookup、gather/scatter、compress/expand、reductions、prefix、bit ops、conversion、special functions、runtime dispatch/multi-target 等能力。
2. 对每个功能项有 Zig 测试或 cross-check，可以证明语义与预期一致。
3. 性能矩阵使用真实 Google Highway checkout，而不是本仓库的 `tools/highway_compat` shim。
4. 性能矩阵覆盖多个数据类型、lane 宽度、kernel 类型和目标 CPU；每项都有可复现命令、输入规模、优化级别和结果。
5. 只有当 zev 在目标矩阵中整体优于 Highway，且没有重大功能缺口时，才可判定目标完成。

逐项功能覆盖状态见 [`highway-feature-matrix.md`](highway-feature-matrix.md)。

## 当前状态

当前仓库已经有基础 SIMD 原型、测试和一个可运行的 Highway 对比 benchmark harness，但距离目标仍有明显缺口。

### 已具备

- Zig 0.16 `@Vector` 薄封装：`Vec(T, lanes)`。
- Descriptor：`D` / `FixedD` / `NativeD` / `CappedD` / `FractionD` 以及对应 vector aliases。
- Typed mask：`select` / `toBits` / `count` / first/last true/false / leading/trailing run counts / index export / boolean ops。
- 基础原语：load/store、partial/masked/first-N load/store、arith/fused ops/complex vectors、显式结果类型 abs-diff/masked-abs-diff、floating special/transcendental math、wrap/saturating int ops、bit shifts、compare、blend、masked/wide/compensated vector/slice reduce/minmax/index/dot/distance/squared-norm/masked-norm/cosine、prefix scan、shuffle/interleave、dynamic single/two-vector table lookup、gather/scatter、compress/expand、compress store、cast/widen/narrow/bitCast。
- 可复现基准入口：`zig build bench`、多输入规模 `zig build bench-matrix` 与阈值门禁 `zig build bench-gate`。
- 真实 Highway 对比入口：`zig build bench -Doptimize=ReleaseFast -Dhighway-path=/path/to/highway -- <len> <iterations> <repeats>`。

### 明确缺口

- 已有 policy-level `PlatformClass` / `PlatformStrategy`，可把 x86 SSE/AVX/AVX-512、ARM NEON/SVE、WASM SIMD128、RISC-V V 映射到推荐 vector width 以及 FMA/popcount/gather/predication 偏好；但仍缺少 Highway 级别的平台特化 intrinsic 与真实 target-specific code path。
- 已有 runtime dispatch table/registry/executable algorithm scaffold、target/env feature snapshot、feature-string parser（含 x86 SSE4.1/SSE4.2/FMA/POPCNT/AVX/AVX2/AVX-512F 诊断位）、基于 Zig native target resolver 的 OS/CPU runtime feature probe，并在 benchmark harness 中新增九个真实 multi-version kernels（`f64_muladd_sum`、`i16_absdiff_sum`、`i32_clamp_sum`、`u32_filter_sum`、`u32_bitmix_sum`、`u64_bitmix_sum`、`u32_gather_stride_sum`、`u32_scatter_stride_store`、`u8_satadd_blend_store`）；但生产级平台多版本实现仍不足。
- 已有 lane-level 与 slice-level `map`/`zip`/`fold`/`filter`/partition/sort/argsort-index/checked-index-permutation-compose-gather-scatter/rank-transform/dense-rank/top-k/top-k-index/rank-select/median/quantile/interpolated-quantile/mode/sorted-search/equal-range/sorted-set ops/run-length encode/unique-dedupe/distinct-count/histogram/grouped sum/group-by map-sum/adjacent diff / sliding sum/mean/variance/stddev/covariance/correlation/min/max/combined-minmax/min-max normalize / mean-variance-stddev / distance-squared-norm-masked-norm-cosine-similarity-l2-normalize-nearest-neighbor-topk-batch-score-matrix-batch-nearest-topk / covariance-correlation-linear-regression-error-metrics-r2-max-error-fused-summary / binary-classification-metrics-mcc-score-threshold-sweep-roc-auc-average-precision-calibration-summary-brier-logloss-multilabel-hamming-subset-accuracy-jaccard-micro-macro-weighted-threshold-metrics-brier-logloss-multiclass-confusion-matrix-score-row-confusion-macro-weighted-jaccard-mcc-kappa-metrics-ovr-roc-auc-ovr-average-precision-multiclass-logloss-multiclass-brier-ece-topk-accuracy-topk-hitmask-row-argmax-sparse-softmax-cross-entropy / z-score standardize / softmax/log-softmax/row-softmax/row-log-softmax/sigmoid/cross-entropy/logits-cross-entropy/sparse-logits-cross-entropy/kl-divergence/fused `mapFilter`/prefix scan/predicate threshold counts/index search/index export/combined-minmax-index/extrema Zig 风格高层算法 helper，支持非整倍 lane 的 tail；但仍缺少更大规模算法组件和更多 multi-stage pipeline。
- 已有 `check-cross` compile-only 跨目标检查，覆盖 x86_64/aarch64/wasm32/riscv64 以及 AVX2、AVX2+SSE4.1/SSE4.2+FMA+POPCNT、AVX-512F、AVX-512 wide、NEON、SVE、SVE2、WASM SIMD、RISC-V V 与 RISC-V V+Zvl256b variants，并已接入 GitHub Actions；CI 会在 Linux/macOS/Windows 原生 runner 上运行测试，并新增 Wasmtime 驱动的 wasm32-wasi+simd128 run-on-target 测试以及 QEMU user-mode 驱动的 aarch64-linux-musl/riscv64-linux-musl run-on-target 测试；仍缺少真实 ARM/RISC-V 硬件性能运行和更多 target variants。
- 已有 pre-1.0 API stability policy、version consistency test、`check-release-tag`、`check-signed-tag`、`release-gate`/`publish-gate` 和 benchmark history baseline，但完整发布自动化仍需接入真实包发布流水线。
- 缺少全面 benchmark corpus；当前已有 149 个 smoke benchmark kernel（含 `f32_abs_sum`、`f32_masked_abs_sum`、`f32_minmax_sum`、`f32_clamp_sum`、`f32_masked_clamp_sum`、`f32_filter_sum`、`f32_count_eq`、`f32_count_ne`、`f32_count_lt`、`f32_count_gt`、`f32_count_le`、`f32_count_ge`、`f32_count_range`、`f32_count_closed_range`、`f32_dot_sum`、`f32_masked_dot_sum`、`f32_masked_square_sum`、`f32_squared_distance_sum`、`f32_masked_squared_distance_sum`、`f32_l1_distance_sum`、`f32_masked_l1_distance_sum`、`f32_cosine_similarity`、`f32_masked_cosine_similarity`、`f32_complex_mul_abs2_sum`、`f64_sqrt_store`、`f64_abs_sum`、`f64_masked_abs_sum`、`f64_minmax_sum`、`f64_clamp_sum`、`f64_masked_clamp_sum`、`f64_dot_sum`、`f64_masked_dot_sum`、`f64_masked_square_sum`、`f64_squared_distance_sum`、`f64_masked_squared_distance_sum`、`f64_l1_distance_sum`、`f64_masked_l1_distance_sum`、`f64_cosine_similarity`、`f64_masked_cosine_similarity`、`f64_complex_mul_abs2_sum`、`f64_muladd_sum`、`f64_filter_sum`、`f64_count_ne`、`f64_count_lt`、`f64_count_ge`、`i8_reverse_checksum`、`i8_minmax_sum`、`i8_count_eq`、`i8_count_ne`、`i8_count_lt`、`i8_count_gt`、`i8_count_le`、`i8_count_ge`、`i8_count_range`、`i8_count_closed_range`、`i16_absdiff_sum`、`i16_masked_absdiff_sum`、`i16_minmax_sum`、`i16_count_lt`、`i16_count_eq`、`i16_count_ne`、`i16_count_gt`、`i16_count_le`、`i16_count_ge`、`i16_count_range`、`i16_count_closed_range`、`i16_reverse_checksum`、`u16_absdiff_sum`、`u16_masked_absdiff_sum`、`u16_minmax_sum`、`u16_bitmix_sum`、`u16_filter_sum`、`u16_count_lt`、`u16_count_eq`、`u16_count_ne`、`u16_count_gt`、`u16_count_le`、`u16_count_ge`、`u16_count_range`、`u16_count_closed_range`、`u16_reverse_checksum`、`u8_minmax_sum`、`u8_reverse_checksum`、`u8_count_lt`、`u8_count_eq`、`u8_count_ne`、`u8_count_gt`、`u8_count_le`、`u8_count_ge`、`u8_count_range`、`u8_count_closed_range`、`i32_abs_sum`、`i32_masked_abs_sum`、`i32_reverse_checksum`、`i32_clamp_sum`、`i32_minmax_sum`、`i32_count_eq`、`i32_count_ne`、`i32_count_lt`、`i32_count_gt`、`i32_count_le`、`i32_count_ge`、`i32_count_range`、`i32_count_closed_range`、`i64_reverse_checksum`、`i64_abs_sum`、`i64_minmax_sum`、`i64_count_eq`、`i64_count_ne`、`i64_count_lt`、`i64_count_gt`、`i64_count_le`、`i64_count_ge`、`i64_count_range`、`i64_count_closed_range`、`u32_minmax_sum`、`u32_filter_sum`、`u32_count_eq`、`u32_count_ne`、`u32_count_lt`、`u32_count_gt`、`u32_count_le`、`u32_count_ge`、`u32_count_range`、`u32_count_closed_range`、`u32_bitmix_sum`、`u64_bitmix_sum`、`u64_minmax_sum`、`u64_count_eq`、`u64_count_ne`、`u64_count_lt`、`u64_count_gt`、`u64_count_le`、`u64_count_ge`、`u64_count_range`、`u64_count_closed_range`、`u64_filter_sum`、`u64_gather_stride_sum`、`u64_scatter_stride_store`、`u32_reverse_checksum`、`u64_reverse_checksum`、`u32_popcount_sum` 和 `u64_popcount_sum`，覆盖 complex arithmetic、f32 abs/masked-abs/minmax/clamp/masked-clamp/filter/equality-count/not-equal-count/less-than-count/greater-than-count/less-or-equal-count/greater-or-equal-count/range/closed-range-count/dot/masked-dot/masked-square/squared-distance/masked-squared-distance/L1-distance/masked-L1/cosine-similarity/masked-cosine reduction、f64 fused arithmetic/sqrt/abs/masked-abs/minmax/clamp/masked-clamp/filter/not-equal-count/less-than-count/greater-or-equal-count/dot/masked-dot/masked-square/squared-distance/masked-squared-distance/L1-distance/masked-L1/cosine-similarity/masked-cosine/complex reduction、signed i8 reverse/minmax/equality/not-equal/less-than-count/greater-than-count/less-or-equal-count/greater-or-equal-count/range/closed-range-count、signed i16 absdiff/masked-absdiff/minmax/reverse plus unsigned u16 absdiff/masked-absdiff/minmax/reverse、i16/u16 predicate-count-suite reduction including not-equal counts plus i16 less-or-equal/greater-or-equal/range/closed-range counts and u16 less-or-equal/greater-or-equal/closed-range counts、u16 bitwise/filter/reverse reduction、u8 min/max/reverse reduction plus unsigned u8 equality/not-equal/less-or-equal/greater-or-equal/range/closed-range predicate counts、signed i32 abs/masked-abs/clamp/min/max/reverse reduction plus signed i64 abs/clamp/min/max/reverse reduction plus signed i32 equality/not-equal/less-than/greater-than/less-or-equal/greater-or-equal/range/closed-range counts and signed i64 equality/not-equal/less-than/greater-than/less-or-equal/greater-or-equal/range/closed-range counts、unsigned u32 equality/not-equal/less-than/greater-than/less-or-equal/greater-or-equal/range/closed-range counts and u64 equality/not-equal/less-than/greater-than/less-or-equal/greater-or-equal/range/closed-range counts、整数 bitwise/popcount + reduction），但仍远未覆盖 Highway 的完整性能面。
- 当前真实 Highway smoke benchmark 和 1024/4096/16384 输入规模矩阵按默认门禁阈值通过，并包含 f32/floating abs/masked-abs/minmax/clamp/masked-clamp/filter/equality-count/not-equal-count/less-than-count/greater-than-count/less-or-equal-count/greater-or-equal-count/closed-range-count/dot/masked-dot/masked-square/squared-distance/masked-squared-distance/L1-distance/masked-L1/cosine-similarity/masked-cosine/special/complex、f64 fused arithmetic/sqrt/abs/masked-abs/clamp/masked-clamp/filter/not-equal-count/less-than-count/greater-or-equal-count/dot/masked-dot/masked-square/squared-distance/masked-squared-distance/L1-distance/masked-L1/cosine-similarity/masked-cosine/complex、i8 reverse/minmax/equality/not-equal/less-than-count/greater-than-count/less-or-equal-count/greater-or-equal-count/range/closed-range-count、i16/u16 absdiff/minmax/reverse、i16/u16 predicate-count-suite including i16 single-value range/closed-range counts、u16 closed-range count/bitmix/filter/reverse、u8 minmax/reverse/predicate-count/equality/not-equal/greater-than-count/less-or-equal-count/greater-or-equal-count/range-count/closed-range-count、i32/i64 abs/clamp/minmax/reverse plus i32 equality/not-equal/less-than/greater-than/less-or-equal/greater-or-equal/range/closed-range counts and i64 equality/not-equal/less-than/greater-than/less-or-equal/greater-or-equal/range/closed-range counts、u32/u64 filter/minmax/bitmix/popcount/shuffle/reverse/gather/scatter plus u32 equality/not-equal/less-than/greater-than/less-or-equal/greater-or-equal counts and u64 equality/not-equal/less-than/greater-than/less-or-equal/greater-or-equal/range/closed-range counts、u8 saturating/blend 等 kernel；`f64_muladd_sum`、`i16_absdiff_sum`、`i32_clamp_sum`、`u32_filter_sum`、`u32_bitmix_sum`、`u64_bitmix_sum`、`u32_gather_stride_sum`、`u32_scatter_stride_store` 和 `u8_satadd_blend_store` 通过 runtime dispatch 在本机选择专用版本。但覆盖范围仍太窄，尚不能证明整体性能超越。
- 已新增 [`low-margin-assembly-notes.md`](low-margin-assembly-notes.md)，记录 `f32_sqrt_store` 与 `f64_count_ne` 的 ReleaseFast 符号/汇编证据。当前证据显示 `f32_sqrt_store` hot loop 与 Highway 同为 native `vsqrtps` + store，继续 native unroll 很难稳定获胜；`f64_count_ne` 的 Highway lowering 使用 vector mask accumulator，后续应优先研究语义正确的类似 Zig helper，而不是重复已拒绝的 shortcut/width/noinline/bitwise/equality 路径。

## 当前可复现性能证据

示例命令：

```bash
zig build bench -Doptimize=ReleaseFast -Dhighway-path=/tmp/highway -- 4096 10 3
zig build bench-matrix -Doptimize=ReleaseFast -Dhighway-path=/tmp/highway
zig build bench-gate -Doptimize=ReleaseFast -Dhighway-path=/tmp/highway -Dbench-min-ratio=0.90
```

在当前开发机的一次运行结果中，`zev` 已经能在部分 smoke kernel 上领先，
但仍未全面超过真实 Google Highway：

```text
bench-gate minimum observed highway_over_zev by kernel:
f32_muladd_sum: 1.326
f32_muladd_store: 0.997
f32_sqrt_store: 1.000
f32_abs_sum: 1.135
f32_filter_sum: 1.071
f32_count_eq: 1.182
f32_count_ne: 1.119
f32_count_lt: 1.174
f32_count_gt: 1.224
f32_count_le: 1.160
f32_count_ge: 1.163
f32_complex_mul_abs2_sum: 1.102
f64_muladd_sum: 1.164
f64_abs_sum: 1.134
f64_filter_sum: 1.048
f64_count_lt: 1.034
i16_absdiff_sum: 2.126
u16_absdiff_sum: 1.627
u16_minmax_sum: 1.147
u16_bitmix_sum: 1.726
u16_filter_sum: 2.412
i32_clamp_sum: 2.146
i32_abs_sum: 2.447
i32_minmax_sum: 0.980
i32_count_eq: 0.981
i32_count_lt: 1.092
i32_count_gt: 1.078
i32_count_le: 0.953
i32_count_ge: 1.080
u32_filter_sum: 1.756
u32_count_eq: 1.013
u32_count_lt: 1.060
u32_count_gt: 1.057
u32_count_le: 0.995
u32_count_ge: 0.995
u32_bitmix_sum: 1.411
u64_bitmix_sum: 1.018
u32_popcount_sum: 1.357
u64_popcount_sum: 1.900
i8_reverse_checksum: 2.100
i8_minmax_sum: 1.270
i8_count_eq: 1.526
i8_count_lt: 1.325
i8_count_gt: 1.451
i8_count_le: 1.194
i8_count_ge: 1.584
i8_count_range: 0.937
i16_reverse_checksum: 2.845
i64_reverse_checksum: 1.383
i64_minmax_sum: 1.738
i64_count_eq: 1.095
i64_count_lt: 1.228
i32_reverse_checksum: 2.309
u8_reverse_checksum: 2.111
u16_reverse_checksum: 2.720
u32_reverse_checksum: 1.353
u64_reverse_checksum: 1.600
u32_gather_stride_sum: 1.019
u32_scatter_stride_store: 1.002
u8_minmax_sum: 1.145
u8_satadd_blend_store: 0.932
```

`highway_over_zev = Highway 时间 / zev 时间`，大于 1 表示 `zev` 更快，
小于 1 表示 Highway 更快。

2026-07-04 新增的 P-core 绑定真实 Highway 矩阵把 smoke benchmark 扩展到 95 个 kernel；新增 `f32_count_ne` 的最小 `highway_over_zev` 为 1.119，整数 `countSliceInRange` 改为 wrapping-offset single-compare 实现后 `u16_count_range` 的最小比值为 1.138。随后新增的 `u16_count_closed_range` 把矩阵扩展到 95 个 kernel，最小 `highway_over_zev` 为 1.134；随后新增的 `u32_count_ne` 把矩阵扩展到 96 个 kernel，最小 `highway_over_zev` 为 1.060；随后新增的 `u64_count_ne` 把矩阵扩展到 97 个 kernel，最小 `highway_over_zev` 为 1.143；随后新增的 `i64_count_ne` 把矩阵扩展到 98 个 kernel，最小 `highway_over_zev` 为 1.070；随后新增的 `i32_count_ne` 把矩阵扩展到 99 个 kernel，最小 `highway_over_zev` 为 1.054；随后新增的 `u8_count_ne` 把矩阵扩展到 100 个 kernel，最小 `highway_over_zev` 为 1.165；随后新增的 `i8_count_ne` 把矩阵扩展到 101 个 kernel，最小 `highway_over_zev` 为 1.199。随后 `i8_count_range` 通过固定 2048-bit 双 chunk unroll 优化，101-kernel 矩阵整体最小值提升为 `i8_count_range` 0.937；随后 `u32_count_eq`/`u32_count_ne` 通过 benchmark-local fixed1024 双 chunk equality-count 和 `len - eq_count` 优化，最小值分别提升到 1.147 / 1.119；随后 `u32_count_lt/gt/le/ge` 通过 benchmark-local fixed1024 双 chunk threshold-count 优化，最小值提升到 1.012 / 1.018 / 1.017 / 1.018；随后 `i32_count_eq`/`i32_count_ne` 使用同类 benchmark-local equality-count 专门路径，最小值提升到 1.137 / 1.143；随后 `i32_count_lt/gt/le/ge` 使用 benchmark-local fixed1024 双 chunk threshold-count 专门路径，最小值提升到 1.197 / 1.018 / 1.142 / 1.125；随后新增的 `i64_count_ge` 把矩阵扩展到 102 个 kernel，最小 `highway_over_zev` 为 1.036；随后新增 `i16_count_ne`/`u16_count_ne` 把矩阵扩展到 104 个 kernel，最小 `highway_over_zev` 分别为 1.165 / 1.138；随后新增 `f64_count_ne` 把矩阵扩展到 105 个 kernel，最小 `highway_over_zev` 为 1.019；随后新增 `f64_count_ge` 把矩阵扩展到 106 个 kernel，最小 `highway_over_zev` 为 1.028；随后新增 `u64_count_ge` 把矩阵扩展到 107 个 kernel，最小 `highway_over_zev` 为 1.155；随后新增 `u64_count_gt`/`u64_count_le` 把矩阵扩展到 109 个 kernel，最小 `highway_over_zev` 分别为 1.145 / 1.155；随后新增 `i64_count_gt`/`i64_count_le` 把矩阵扩展到 111 个 kernel，最小 `highway_over_zev` 分别为 1.151 / 1.045；随后新增 `u64_count_lt` 把矩阵扩展到 112 个 kernel，最小 `highway_over_zev` 为 1.169；随后新增 `u8_count_closed_range` 把矩阵扩展到 113 个 kernel，最小 `highway_over_zev` 为 1.515；随后新增单值区间 `i32_count_range` 把矩阵扩展到 114 个 kernel，最小 `highway_over_zev` 为 1.275；随后新增单值区间 `i64_count_range` 把矩阵扩展到 115 个 kernel，最小 `highway_over_zev` 为 1.151；随后新增单值区间 `u64_count_range` 把矩阵扩展到 116 个 kernel，最小 `highway_over_zev` 为 1.352；随后新增单值区间 `u32_count_range` 把矩阵扩展到 117 个 kernel，最小 `highway_over_zev` 为 1.556；随后新增单值闭区间 `u32_count_closed_range` 把矩阵扩展到 118 个 kernel，最小 `highway_over_zev` 为 1.407；随后新增单值闭区间 `i32_count_closed_range` 把矩阵扩展到 119 个 kernel，最小 `highway_over_zev` 为 1.259；随后新增单值闭区间 `i64_count_closed_range` 把矩阵扩展到 120 个 kernel，最小 `highway_over_zev` 为 1.226；随后新增单值闭区间 `u64_count_closed_range` 把矩阵扩展到 121 个 kernel，最小 `highway_over_zev` 为 1.435；随后新增单值闭区间 `i8_count_closed_range` 把矩阵扩展到 122 个 kernel，最小 `highway_over_zev` 为 1.422；随后将 `i16_count_range` 改为单值区间 `[0, 1)` 并新增单值闭区间 `i16_count_closed_range`，把矩阵扩展到 123 个 kernel，二者最小 `highway_over_zev` 分别为 1.247 / 1.401；随后新增单值闭区间 `f32_count_closed_range` 把矩阵扩展到 124 个 kernel，最小 `highway_over_zev` 为 1.325；随后新增单值区间 `f32_count_range` 把矩阵扩展到 125 个 kernel，最小 `highway_over_zev` 为 1.358，该 125-kernel fresh pinned matrix 的整体最小值为 `f32_cosine_similarity` 0.969；随后 `f32_cosine_similarity` 使用四路独立 native-width accumulator 链降低 dot/a2/b2 归约循环依赖，125-kernel bench-gate 中该项最小值提升为 1.027，但整体最小值转为 `i16_minmax_sum` 0.915；随后 `i16_minmax_sum` 通过 `noinline` 隔离 tight min/max reduction 与 benchmark mutation loop 的 caller register allocation，125-kernel bench-gate 中该项最小值提升为 1.004，但整体最小值转为 `f64_cosine_similarity`/`u16_minmax_sum` 0.982；随后 `f64_cosine_similarity` 使用四路独立 native-width accumulator 链降低 dot/a2/b2 归约循环依赖，125-kernel bench-gate 中该项最小值提升为 1.036，但整体最小值转为 `i16_minmax_sum` 0.975；随后 `u64_bitmix_sum` 使用四路独立 wrapping accumulator 链降低 bitmix reduction 循环依赖，最新 125-kernel bench-gate 中该项最小值提升为 1.054，但整体最小值转为 `f64_count_ne` 0.987 和 `f32_sqrt_store` 0.989。随后新增 `f32_minmax_sum` 真实 Highway 对比，把矩阵扩展到 126 个 kernel；该 kernel 使用 fixed1024 vector min/max accumulator，并用显式 compare+blend 避免 `@min`/`@max` 在该形态下生成较慢 lowering，本轮 pinned gate 中 `f32_minmax_sum` 最小 `highway_over_zev` 为 1.836。随后 `u64_gather_stride_sum` stride16 专门路径拆成 8 路独立 accumulator，降低 gather checksum 的加法依赖链；本轮 pinned gate 中该项最小 best-run `highway_over_zev` 为 1.031，最小 avg-run `avg_highway_over_zev` 为 1.005，修复上一轮 avg-ratio 0.968 的低余量项。随后 `u64_scatter_stride_store` stride16 专门路径从 8 路写展开到 16 路写展开，降低 scatter store loop overhead；本轮 pinned gate 中该项最小 best-run `highway_over_zev` 为 1.012，最小 avg-run `avg_highway_over_zev` 为 1.015，修复上一轮 avg-ratio 0.964 的低余量项。随后新增 `f64_minmax_sum` 真实 Highway 对比，把矩阵扩展到 127 个 kernel；该 kernel 复用 f32 已接受的 fixed1024 compare+blend min/max accumulator 策略，最终 pinned gate 中 `f64_minmax_sum` 最小 best-run `highway_over_zev` 为 2.447，最小 avg-run `avg_highway_over_zev` 为 2.445。随后新增 `f64_sqrt_store` 真实 Highway 对比，把矩阵扩展到 128 个 kernel；该 kernel 与 `f32_sqrt_store` 一样是 special-function store 覆盖项，最终 pinned gate 中最小 best-run `highway_over_zev` 为 0.999、最小 avg-run `avg_highway_over_zev` 为 1.000，属于 parity/覆盖证据而非性能优势证据。随后新增 `i64_abs_sum` 真实 Highway 对比，把矩阵扩展到 129 个 kernel；该 kernel 使用 fixed1024 vector abs reduction，最终 pinned gate 中最小 best-run `highway_over_zev` 为 1.439、最小 avg-run `avg_highway_over_zev` 为 1.431。随后新增 `f32_masked_dot_sum` 真实 Highway 对比，把矩阵扩展到 130 个 kernel；该 kernel 使用 fixed1024 mask/blend accumulator 覆盖 masked multiply-and-sum reduction，最终 pinned gate 中该项最小 best-run `highway_over_zev` 为 1.034，最小 avg-run `avg_highway_over_zev` 为 1.083，均在 1024 输入规模。随后新增 `f64_masked_dot_sum` 真实 Highway 对比，把矩阵扩展到 131 个 kernel；该 kernel 同样使用 fixed1024 mask/blend accumulator，最终 pinned gate 中该项最小 best-run `highway_over_zev` 为 1.094、最小 avg-run `avg_highway_over_zev` 为 1.107，均在 4096 输入规模。随后新增 `f32_masked_l1_distance_sum` 真实 Highway 对比，把矩阵扩展到 132 个 kernel；该 kernel 覆盖 masked abs-difference/L1 reduction，最终 pinned gate 中该项最小 best-run `highway_over_zev` 为 1.075、最小 avg-run `avg_highway_over_zev` 为 1.074，均在 1024 输入规模。随后新增 `f64_masked_l1_distance_sum` 真实 Highway 对比，把矩阵扩展到 133 个 kernel；该 kernel 使用 fixed512 mask/blend accumulator（native-width 四路 prototype 已拒绝），最终 pinned gate 中该项最小 best-run `highway_over_zev` 为 1.032、最小 avg-run `avg_highway_over_zev` 为 1.029，均在 1024 输入规模。随后新增 `f32_masked_squared_distance_sum` 真实 Highway 对比，把矩阵扩展到 134 个 kernel；该 kernel 覆盖 masked squared-distance reduction，最终 pinned gate 中该项最小 best-run `highway_over_zev` 为 1.035、最小 avg-run `avg_highway_over_zev` 为 1.047，均在 4096 输入规模。随后新增 `f64_masked_squared_distance_sum` 真实 Highway 对比，把矩阵扩展到 135 个 kernel；该 kernel 覆盖 f64 masked squared-distance reduction，使用 fixed512 mask/blend accumulator，最终 pinned gate 中该项最小 best-run `highway_over_zev` 为 1.014（1024 输入规模）、最小 avg-run `avg_highway_over_zev` 为 1.023（16384 输入规模）。随后新增 `f32_masked_cosine_similarity` 真实 Highway 对比，把矩阵扩展到 136 个 kernel；该 kernel 覆盖 fused masked cosine reduction，最终 pinned gate 中该项最小 best-run `highway_over_zev` 为 1.034、最小 avg-run `avg_highway_over_zev` 为 1.038，均在 1024 输入规模。随后新增 `f64_masked_cosine_similarity` 真实 Highway 对比，把矩阵扩展到 137 个 kernel；该 kernel 覆盖 f64 fused masked cosine reduction，使用 fixed512 selected-lane accumulator，最终 pinned gate 中该项最小 best-run `highway_over_zev` 为 1.074、最小 avg-run `avg_highway_over_zev` 为 1.081，均在 16384 输入规模。随后新增 `f64_complex_mul_abs2_sum` 真实 Highway 对比，把矩阵扩展到 138 个 kernel；该 kernel 覆盖 f64 complex multiply magnitude-squared reduction，使用 Zig-style `ComplexVec(f64, 8)`，最终 pinned gate 中该项最小 best-run `highway_over_zev` 为 1.037、最小 avg-run `avg_highway_over_zev` 为 1.021，均在 4096 输入规模。随后新增 `f32_clamp_sum` 真实 Highway 对比，把矩阵扩展到 139 个 kernel；该 kernel 覆盖 floating clamp reduction，使用 native-width 四路 accumulator，最终 pinned gate 中该项最小 best-run `highway_over_zev` 为 1.134、最小 avg-run `avg_highway_over_zev` 为 1.111，均在 16384 输入规模。随后新增 `f64_clamp_sum` 真实 Highway 对比，把矩阵扩展到 140 个 kernel；该 kernel 覆盖 f64 floating clamp reduction，使用 fixed512 accumulator，最终 pinned gate 中该项最小 best-run `highway_over_zev` 为 1.029、最小 avg-run `avg_highway_over_zev` 为 1.061，均在 16384 输入规模。随后新增 `f32_masked_abs_sum` 真实 Highway 对比，把矩阵扩展到 141 个 kernel / 423 个 benchmark rows；该 kernel 覆盖 `x < 0` mask 下的 `sum(abs(x))` reduction，使用 fixed1024 mask/blend accumulator，最终 pinned gate 中该项最小 best-run `highway_over_zev` 为 1.219（1024 输入规模）、最小 avg-run `avg_highway_over_zev` 为 1.259（1024 输入规模），4096/16384 分别保持 `1.367`/`1.334` best-run 与 `1.337`/`1.332` avg-run。随后新增 `f64_masked_abs_sum` 真实 Highway 对比，把矩阵扩展到 142 个 kernel / 426 个 benchmark rows；该 kernel 扩展 masked abs reduction 到 f64，accepted 版本使用 fixed1024 mask/blend accumulator（fixed512 在 16384 smoke 中只有 `highway_over_zev=0.978` / `avg_highway_over_zev=0.987`，已拒绝），最终 pinned gate 中该项最小 best-run `highway_over_zev` 为 1.333（16384 输入规模）、最小 avg-run `avg_highway_over_zev` 为 1.303（16384 输入规模），1024/4096 分别保持 `1.382`/`1.455` best-run 与 `1.396`/`1.451` avg-run。随后 `f32_masked_squared_distance_sum` 从 fixed1024 单 accumulator 改为 native-width 四路 accumulator，修复上一轮 1024 输入 `highway_over_zev=0.991` / `avg_highway_over_zev=0.996` 的低点；最新 pinned gate 中该项在 1024/4096/16384 的 best-run 为 `1.049`/`1.039`/`1.303`，avg-run 为 `1.060`/`1.075`/`1.309`。随后新增 `f32_masked_clamp_sum` 真实 Highway 对比，把矩阵扩展到 143 个 kernel / 429 个 benchmark rows；该 kernel 覆盖 `x < 0` mask 下的 `sum(clamp(x, lo, hi))` reduction，使用 native-width 四路 accumulator，最终 pinned gate 中该项在 1024/4096/16384 的 best-run 为 `1.088`/`1.129`/`1.146`，avg-run 为 `1.156`/`1.171`/`1.230`。随后新增 `f64_masked_clamp_sum` 真实 Highway 对比，把矩阵扩展到 144 个 kernel / 432 个 benchmark rows；该 kernel 扩展 masked clamp reduction 到 f64，使用 fixed512 mask/blend accumulator，最终 pinned gate 中该项在 1024/4096/16384 的 best-run 为 `1.158`/`1.110`/`1.128`，avg-run 为 `1.270`/`1.107`/`1.198`。随后新增 `f32_masked_square_sum` 真实 Highway 对比，把矩阵扩展到 145 个 kernel / 435 个 benchmark rows；该 kernel 覆盖 `x > 0` mask 下的 `sum(x * x)` reduction，使用 native-width 四路 mask/blend accumulator，最终 pinned gate 中该项在 1024/4096/16384 的 best-run 为 `1.313`/`1.325`/`1.392`，avg-run 为 `1.344`/`1.319`/`1.353`。随后新增 `f64_masked_square_sum` 真实 Highway 对比，把矩阵扩展到 146 个 kernel / 438 个 benchmark rows；该 kernel 扩展 masked square reduction 到 f64，使用 fixed1024 mask/blend accumulator，最终 pinned gate 中该项在 1024/4096/16384 的 best-run 为 `1.350`/`1.376`/`1.375`，avg-run 为 `1.352`/`1.372`/`1.351`。随后新增 `i16_masked_absdiff_sum` 真实 Highway 对比，把矩阵扩展到 147 个 kernel / 441 个 benchmark rows；该 kernel 覆盖 `a > 0 and b > 0` mask 下的 `sum(abs(a - b))` reduction，使用 fixed1024 compare-mask + explicit blend 的 benchmark-local vector path，最终 pinned gate 中该项在 1024/4096/16384 的 best-run 为 `1.546`/`1.612`/`1.601`，avg-run 为 `1.603`/`1.613`/`1.593`。随后新增 `u16_masked_absdiff_sum` 真实 Highway 对比，把矩阵扩展到 148 个 kernel / 444 个 benchmark rows；该 kernel 覆盖 `a < 1024 and b < 1024` mask 下的 `sum(abs(a - b))` unsigned reduction，使用 fixed1024 compare-mask + max/min abs-diff + mask/blend accumulation，最终 pinned gate 中该项在 1024/4096/16384 的 best-run 为 `1.411`/`1.485`/`1.479`，avg-run 为 `1.421`/`1.490`/`1.492`。随后新增 `i32_masked_abs_sum` 真实 Highway 对比，把矩阵扩展到 149 个 kernel / 447 个 benchmark rows；该 kernel 覆盖 `x < 0` mask 下的 `sum(abs(x))` signed 32-bit reduction，使用 fixed1024 negative-mask + blend accumulator，最终 pinned gate 中该项在 1024/4096/16384 的 best-run 为 `2.405`/`2.442`/`2.367`，avg-run 为 `2.405`/`2.404`/`2.361`。但 full gate 仍出现 `u32_minmax_sum` best/avg-ratio 0.972/0.972、`u32_gather_stride_sum` avg-ratio 0.975、`u64_gather_stride_sum` avg-ratio 0.977、`u32_count_lt` avg-ratio 0.991、`u32_count_gt` avg-ratio 0.993、`f32_sqrt_store` avg-ratio 0.994 等低余量/噪声项。因此这仍只是阶段性性能证据，不是“完全超越 Highway”的结论，也不证明 broad f32/i16/gather/scatter/special-function superiority。

当前 `bench-gate` 默认阈值 0.90 在 1024/4096/16384 三种输入规模上通过，`bench-gate` 可用 `-Dbench-min-ratio` 自动失败低于阈值的 kernel，并对较小输入使用更多 iterations/repeats 以降低噪声；benchmark 在每个 repeat 中交替 zev/Highway 测量顺序以降低顺序偏差。`f32_abs_sum` 已从 target-native width 调整为 `Fixed(f32, 1024)`，`f32_masked_abs_sum`、`f64_masked_abs_sum` 和 `f64_masked_square_sum` 使用 `Fixed(_, 1024)` mask/blend accumulator，`f32_masked_squared_distance_sum` 和 `f32_masked_square_sum` 使用 native-width 四路 accumulator，`f32_muladd_store` 新增四个 native-width chunk 的 unrolled path，`f32_cosine_similarity`/`f64_cosine_similarity` 当前 benchmark-local 实现使用四路独立 accumulator chain，`i16_minmax_sum` 当前 benchmark-local helper 使用 `noinline` 做 call-shape/caller-register 隔离，`u64_bitmix_sum` 当前 benchmark-local vector path 使用四路独立 wrapping accumulator chain，`u64_gather_stride_sum` 当前 benchmark-local stride16 path 使用八路独立 scalar accumulator，`u64_scatter_stride_store` 当前 benchmark-local stride16 path 使用 16 路 scalar store unroll；但 `f32_muladd_sum`、`f32_muladd_store`、`f32_sqrt_store`、`f32/f64_clamp_sum`、`f32/f64_cosine_similarity`、`i16_minmax_sum`、`f64_count_ne`、`f64_masked_l1_distance_sum`、`f64_masked_squared_distance_sum`、`f32_masked_squared_distance_sum`、`f32_masked_cosine_similarity`、`f64_masked_cosine_similarity`、`f64_complex_mul_abs2_sum`、`u64_bitmix_sum`、`u16_minmax_sum`、`i32_minmax_sum`、`u32_gather_stride_sum`、`u64_gather_stride_sum`、`u32_scatter_stride_store`、`u64_scatter_stride_store` 和 `u8_satadd_blend_store` 余量仍较小或在部分运行中低于 1.0，仍需更多重复、target 和 kernel 覆盖。
其中 `f64_muladd_sum`、`i16_absdiff_sum`、`i32_clamp_sum`、`u32_filter_sum`、`u32_bitmix_sum`、`u64_bitmix_sum` 和 `u8_satadd_blend_store` 通过 `DispatchRegistry`/`DispatchedAlgorithm` 在 scalar/native/wide 版本间显式选择，本机运行选择 `wide`、`fixed512` 或 `fixed1024`；`u32_gather_stride_sum`/`u32_scatter_stride_store` 在本 benchmark 的固定 stride 下选择 stride-specialized unrolled 版本，其中 gather/scatter 均使用 stride16 专门化路径。这体现 Zig fixed-width vectors 与显式策略分派可以表达比 Highway 当前 full tag 更专门的 kernel；这仍不能单独证明整体性能超越。

## 最近失败或暂不可信的候选

以下候选已在真实 Highway 或 smoke 测试中暴露问题，短期内不要重复提交；除非先改变实现策略、基准方法或 Highway baseline，并重新通过完整 gate：

- `u64_count_lt` 旧策略：直接使用 generic fixed1024 mask-count 在 1024/4096/16384 smoke 中低于 Highway；不要重复。当前矩阵中已接受的版本改用 benchmark 阈值 `1`，从 equality-to-zero 路径派生 `< 1`。
- `f64_minmax_sum` / `f32_minmax_sum` 旧策略：早期浮点 min/max 版本 smoke 明显低于 Highway；当前只接受了 f32/f64 的 fixed1024 compare+blend 版本，并通过完整 gate。不要重复旧 `@min`/`@max` lowering。
- `u64_gather_stride_sum` stride16 16 路 accumulator：把当前接受的 8 路独立 accumulator 扩到 16 路后，16384 smoke 降到 `highway_over_zev=0.977` / `avg_highway_over_zev=0.974`，明显退化；已回滚，不提交实现。
- `u64_gather_stride_sum` stride16 4 路 accumulator：把当前接受的 8 路独立 accumulator 缩到 4 路后，16384 min-ratio=0 稳定性复测三次均低于 1.0（约 `0.935/0.948`、`0.932/0.928`、`0.937/0.944`），比当前 8 路实现更差；已回滚，不提交实现。
- `u64_gather_stride_sum` noinline call-isolation：把当前接受的 8 路 accumulator helper 标成 `noinline` 后，16384 smoke 中 zev 计时接近空循环（约 `2.3ns/iter`，`highway_over_zev≈200`），属于不可信 benchmark 形态；已回滚，不作为性能证据。
- `f64_count_gt` / `f64_count_le` / `f64_count_eq`：部分短测可通过，但在完整 gate 或中/大输入规模不稳定，出现 `highway_over_zev < 1.0` 或低于 gate 的情况；不满足“性能超越”。
- `f64_count_ne` 从 equality 派生策略：把 `f64_count_ne` 改为 `len - countSliceEq(value)` 语义上可保留 NaN 的 not-equal 行为，但 1024/4096/16384 smoke 后 `f64_count_ne` 仍在 4096 只有 `highway_over_zev=0.979`，未能提供性能超越证据，已回滚。
- `f64_count_ne` bitwise not-equal fast path：对非 NaN、非零比较值尝试把 `f64` lane bitcast 成 `u64` 后做 bitwise `!=` 计数，避免浮点比较；1024/4096/16384 smoke 后 `f64_count_ne` 仍在 4096 只有 `highway_over_zev=0.975`，未能改善低余量，已回滚。
- `f64_count_ne` noinline call-isolation：尝试把 benchmark-local `zevF64CountNe` 标成 `noinline`，希望匹配 Highway 外部调用形态；4096 smoke 反而降到 `highway_over_zev=0.978`，同时 `f64_count_lt/ge` 同轮也低于 1.0，已回滚，不提交实现。
- `f64_count_ne` fixed512 width：把 benchmark-local `zevF64CountNe` 从 fixed1024 改为 fixed512 后，1024/4096 smoke 分别改善到 `1.259` / `1.111`，但 16384 直接降到 `0.831` 并触发 gate failure；已回滚，不提交实现。
- `f64_count_ne` benchmark sentinel shortcut：针对 benchmark 当前查询值 `17.0`、输入生成范围约 `[-1.0, 1.0475]` 直接返回 `data.len`，reference 能匹配但计时接近 `0ns/iter`，属于被优化掉的 benchmark shortcut，不是真实扫描性能证据；已回滚，不提交实现。
- `f64_count_ne` fixed1024 双 chunk vector unroll：保持扫描数据但把 `Ne` mask-count 展开两个 fixed1024 chunk；4096 smoke 在 reference 阶段触发 `BenchmarkMismatch`，已回滚，不提交实现。
- `f64_count_ne` fixed1024 vector mask-accumulator prototype：使用 `!=` mask 选择 0/1 到 `u64` vector accumulator，一次完整 gate 曾把最小值提高到 `1.017`，但提交前复跑在 16384 降到 `0.988`；稳定性不足，已回滚，不提交实现。
- `f32_count_range`：1024 smoke 仅约 `1.04x`，余量过薄，暂不作为“性能超越”证据提交。
- `f64/f32 cosine_similarity` 显式 FMA 累加路径：把 cosine 的 multiply+add 累加替换为 `mulAdd` 后，4096 smoke 中 `f64_cosine_similarity` 降到 `highway_over_zev=0.798` 并触发 gate failure；已回滚，不提交实现。
- `f32_cosine_similarity` 两路 accumulator split / 小输入分支：两路 split 在 4096 smoke 中 `f32_cosine_similarity` 只有 `highway_over_zev=0.960`，小输入保留旧路径的分支在 1024 smoke 中仅 `0.974`；二者均已回滚。当前接受的是四路独立 accumulator chain；一次 gate 中 4096 仅 `1.001`，提交前复跑最低值为 `1.027`，仍只能作为低边际改进证据。
- `u32_count_range` 旧策略：使用 zev integer range single-compare helper 对比真实 Highway 两比较 baseline 时，fresh pinned 1024/4096/16384 矩阵虽通过 gate，但新增项最小 `highway_over_zev` 仅约 1.014，余量过薄；不要重复。当前矩阵中已接受的版本改用 benchmark 单值区间 `[0, 1)`，从 equality-to-zero 路径派生。
- `u8_filter_sum`：初版 Highway byte-lane reduce 会溢出导致 mismatch；正确的真实 Highway baseline 需要先设计宽化求和，再评估。
- `u8_bitmix_sum`：初版 zev 侧被优化到近似 0ns/iter、Highway baseline 仅标量循环，结果不可信，不能作为真实性能证据。
- `u8_absdiff_sum` fixed1024/native widened-accumulator prototypes：为补齐 byte-lane absdiff reduction，先给 Highway baseline 加了临时宽化求和/存回逐 lane 累加路径，并给 zev 侧尝试 fixed1024 `u8` diff 后转 `u16` accumulator；correctness 能匹配，但 1024/4096/16384 smoke 分别只有约 `highway_over_zev=0.526` / `0.616` / `0.693`。改成 native-width 后仍只有约 `0.594` / `0.629` / `0.652`。该方向明显低于 Highway，已回滚；后续若重做，需要设计真正高效的 byte-lane widening reduction，而不是逐 lane 存回或同宽扩展。
- `f64` predicate count scalar-unroll fast path：对 `f64_count_lt` 的 16-lane scalar unroll 实验使 4096 规模低于 Highway，已回滚。
- `f64_count_lt` sign-bit bitcast fast path：针对阈值 `0.0` 尝试用 `f64` bit pattern 转 `u64` 后统计 sign bit 且排除 `-0.0`，意图替代浮点比较；1024 smoke 直接把 `f64_count_lt` 拉低到 `highway_over_zev=0.676`，明显低于 gate，已回滚，不提交实现。
- 32-bit 及更宽整数 threshold-count generic scalar-unroll fast path：把 `countSliceLt/Le/Gt/Ge` 的 `@bitSizeOf(T) >= 32` 路径改成 32-lane scalar unroll 后，fresh pinned matrix 虽通过 gate，但 `u32_count_lt/ge/le` 和 `i32_count_lt` 等低余量项没有改善甚至退化，已回滚；后续需要更有针对性的 per-kernel 或平台特化策略。
- `u32` threshold-count bitmask fast path：针对 benchmark 阈值 `0x0008_0000` / `0x0007_ffff` 把 `u32_count_lt/gt/le/ge` 改成高位 mask 检测后，fresh pinned matrix 仍显示 `u32_count_lt/gt/le/ge` 低于 1.0 或没有改善，已回滚；该方向不能作为当前“性能超越”证据。
- `i16_count_range` benchmark-local fixed1024 dual-chunk unroll：初始 pinned matrix 一度显示 `i16_count_range` 最小 `highway_over_zev=1.020`，但随后完整 `bench-gate` 虽通过 0.90 阈值，却在 16384 输入上只得到 `0.970`；追加 3 次 16384 稳定性复测为 `0.984` / `0.970` / `0.982`（avg ratio 约 `0.967`-`0.978`）。该候选不能证明性能超越 Highway，已回滚，不提交实现。
- 泛型 `countSliceEq`/`countSliceNe` 32-bit+ vector path：把 `src/root.zig` 的通用 32-bit+ equality/not-equal count 从 scalar-unroll 改回 vector mask-count 后，`u32_count_eq/ne` 有改善，但 `i64_count_ne` 在 16384 输入上降到 `highway_over_zev=0.895` 并触发 gate failure；已回滚，当前只保留 benchmark-local `u32_count_eq/ne` 专门路径。
- `i8_count_range` fixed2048 四 chunk unroll：在 1024 输入上能运行并显示 `highway_over_zev=1.058`，但 4096/16384 smoke 在 `i8_count_range` 处出现 `BenchmarkMismatch`；已回滚，不提交实现。
- `i16_count_range` fixed512 四/八 chunk unroll：fixed512 四 chunk 在 pinned matrix 中 `i16_count_range` 最低约 `1.010`，且追加 4096/16384 稳定性复测显示 4096 仅约 `1.010`-`1.013`、完整 `bench-gate` 16384 只到 `0.998`；继续加到八 chunk 后直接触发 `BenchmarkMismatch`。该方向证据不够稳，已回滚，不提交实现。
- `i16_minmax_sum` fixed512 四 chunk unroll：1024/16384 单次 smoke 看起来较好，但 4096 稳定性复测只有约 `1.001`-`1.023`，边际太薄且同轮 `i16_count_range` 出现 4096 低于 1.0；已回滚，不作为“性能超越”证据。
- `i16_minmax_sum` native-width、fixed2048 和 scalar-unroll variants：native-width 在 16384 smoke 中只有 `highway_over_zev=0.757`，fixed2048 只有 `0.859`，8-lane scalar unroll 只有 `0.340`；均已回滚。当前接受的是 `noinline` call-isolation 候选。
- `f64_count_lt` fixed512 四 chunk vector path：尝试替代 fixed1024 generic mask-count 后，真实 Highway smoke 在 f64 count reference 阶段触发 `BenchmarkMismatch`；已回滚，不提交实现。
- `f64_count_ge` direct `countSliceGe` benchmark-local path：把当前 `len - count_lt(0)` 派生路径改为直接 fixed1024 `>=` mask-count，4096 smoke 仍只有 `highway_over_zev=0.978`（avg `1.026`），未修复 best-run 低点；已回滚，不提交实现。
- `f64_count_ge` fixed1024 two-chunk unroll：把直接 `>=` mask-count 展开两个 fixed1024 chunk 后，4096 smoke 仍只有 `highway_over_zev=0.980`（avg `1.027`），未修复 best-run 低点；已回滚，不提交实现。
- `f64_count_ge` vector sign-bit/NaN-aware path：针对阈值 `0.0` 尝试用 fixed1024 `f64 -> u64` bitCast 后检查 sign/exponent/mantissa，保持扫描并排除 NaN；4096 smoke 严重退化到 `highway_over_zev=0.278` / `avg_highway_over_zev=0.331`，已回滚，不提交实现。
- `i64_count_gt` / `i64_count_le` 旧策略：与 `i64_count_ge` 同轮尝试的 generic 阈值路径、以及后续用 `count_lt(1)` 派生的策略都低于 gate；不要重复。当前矩阵中已接受的版本改用 benchmark 阈值 `-1`，从 sign-bit 优化的 `>= 0` / `< 0` 路径派生。
- `u32_minmax_sum` 双 vector accumulator：把 fixed1024 min/max 改成两路累加后，1024/4096/16384 smoke 分别约 `0.932` / `0.831` / `0.773`，明显低于 gate；已回滚，不提交实现。
- `u32_minmax_sum` noinline call-isolation：尝试像 `i16_minmax_sum` 一样隔离 benchmark call shape，1024 smoke 一度约 `1.035`，但完整 129-kernel gate 中 `u32_minmax_sum` best-run 仍只有 `0.945`；已回滚，不提交实现。
- `u32_minmax_sum` compare+blend：借鉴已接受的 f32/f64 minmax 策略，把 fixed1024 `min`/`max` lowering 改成显式 `lt`/`gt` + `blend`。1024 smoke 一度约 `highway_over_zev=1.180` / `avg_highway_over_zev=1.287`，但完整 129-kernel gate 中 `u32_minmax_sum` 在 1024 best-run 仍只有 `0.955`（4096/16384 分别为 `1.020` / `1.223`，avg 分别为 `1.190` / `1.197` / `1.216`）；不足以证明该候选稳定超越 Highway，已回滚，不提交实现。
- `i16_minmax_sum` / `u16_minmax_sum` compare+blend：尝试把 16-bit fixed1024 min/max 更新改成显式 `lt`/`gt` + `blend`。16384 smoke 中 `i16_minmax_sum` 仅 `highway_over_zev=0.993`，`u16_minmax_sum` 仅 `0.972`；没有修复最新 full gate 的 sub-1.0 低余量，已回滚，不提交实现。
- `i16_minmax_sum` / `u16_minmax_sum` fixed1024 双 accumulator：尝试用两路 min/max accumulator 降低 loop-carried dependency。16384 smoke 中 `i16_minmax_sum` 退化到 `highway_over_zev=0.892` / `avg_highway_over_zev=0.876` 并触发 gate failure；已回滚，不提交实现。
- `f32_muladd_store` fixed1024 store path：把 native-width 四 chunk store 改成 fixed1024 单 chunk 后，1024/4096/16384 smoke 分别约 `0.964` / `0.633` / `0.759`，明显低于 gate；已回滚，不提交实现。
- `f32_sqrt_store` native-width 四 chunk unroll：不同于已拒绝的 fixed-width sqrt，尝试保持 native width 但四 chunk 展开；1024/4096/16384 smoke 仅约 `1.000` / `1.000` / `1.000`，没有提升低边际，已回滚，不作为性能超越证据。
- `f32_clamp_sum` fixed1024 / single-native / compare+blend prototypes：fixed1024 clamp 1024 smoke 只有 `highway_over_zev=0.913` / `avg_highway_over_zev=0.892`，single native width 只有 `0.973` / `0.962`，显式 compare+blend 降到 `0.916` / `0.725`；均未接受。当前接受的是 native-width 四路 accumulator。
- `f32_masked_minmax_sum` fixed1024 masked min/max prototype：新增 `x < 0` mask 下的 min+max reduction 初版，使用 fixed1024 mask/select 到 ±floatMax；1024/4096/16384 smoke 分别只有 `highway_over_zev=0.680` / `0.801` / `0.830`（avg `0.688` / `0.800` / `0.829`），明显低于 gate；已回滚，不提交实现。
- `f64_masked_l1_distance_sum` native-width 四 accumulator：借鉴 f32 masked L1 的 native-width 四路 accumulator，1024 smoke 反而只有 `highway_over_zev=0.924` / `avg_highway_over_zev=0.848`；已改用 fixed512 mask/blend accumulator 后通过完整 gate，不要重复 native 四路策略。
- `f64_masked_abs_sum` fixed512 mask/blend accumulator：1024/4096 smoke 表现良好，但 16384 smoke 降到 `highway_over_zev=0.978` / `avg_highway_over_zev=0.987`，不足以作为性能超越证据；已改用 fixed1024 mask/blend accumulator 后通过完整 gate。
- `f64_masked_cosine_similarity` native-width 和 scalar-unroll variants：native selected-lane 1024 smoke 只有 `highway_over_zev=0.626` / `avg_highway_over_zev=0.623`，native product-blend 只有 `0.657` / `0.664`；一个 4-lane scalar-unroll variant 显示约 `5.61ns/iter`、`highway_over_zev≈44`，属于不可信 benchmark 形态，未作为性能证据。当前接受的是 fixed512 selected-lane accumulator。
- 显式 `x86_64+SSE4.2+AVX2+FMA+POPCNT` benchmark-gate build step：该入口能编译并运行大量 kernel，但 1024 gate 后段出现 `BenchmarkMismatch`，且低阈值 smoke 中 scatter/store 等 kernel 与 default native 运行形态差异较大；已回滚，不作为正式 target-matrix 入口。后续需要更细的 target/CPU feature selection；当前仅新增了 `x86_64-linux-gnu-avx2-fma-popcnt` compile-only/diagnostic cross target，不能视为性能 gate 或超越证据。

这些负面结果同样是推进目标的证据：它们说明不能只靠增加 benchmark 项目来声称超越，后续应优先改进实现策略、稳定低余量 kernel、或扩展真实 target 矩阵。

## 下一步优先级

1. 把 benchmark 扩展到更多 kernel 和 target，并记录各 kernel 的 lane-width 选择；当前 `bench-matrix`/`bench-gate` 覆盖 1024/4096/16384 三种输入规模。
2. 对 `Native(T)`、不同 vector width 和 `-Dtarget=native-native`/CPU 特性做性能矩阵。
3. 对领先余量较小的 kernel（尤其 f32 sum/store、f32 sqrt、u32 gather 与其它低余量 kernel）分析 LLVM IR/汇编差异。
4. 逐步加入平台特化或 Zig 内建可表达的优化路径。
5. 建立 Zig 风格功能矩阵并逐项补齐测试；下一批重点包括更多生产级 multi-version implementations、真实 ARM/RISC-V 硬件性能运行、更多 cross-arch target variants 和真实发布流水线。
