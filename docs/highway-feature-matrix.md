# Highway 功能覆盖矩阵

本文档把“功能上超越 Highway”的目标拆成可审计条目。状态含义：

- ✅ 已有基础实现与测试证据。
- 🟡 部分覆盖，仍需扩展语义、平台或测试。
- ❌ 关键缺口。

| 功能领域 | zev 当前状态 | 证据 | 仍需补齐 |
| --- | --- | --- | --- |
| Descriptor / tag | ✅ `D` / `FixedD` / `NativeD` / `CappedD` / `FractionD` plus vector aliases | `src/root.zig` descriptor tests | 更多 comptime descriptor 组合与策略 |
| Lane types | 🟡 int/f16/f32/f64-style float lanes plus explicit bf16 storage vectors | `isLaneType`、`f16 lane support`、`bf16 storage vector conversions`、现有 int/float tests | native bf16 arithmetic when Zig/target exposes it、平台相关 lane 限制策略 |
| Typed masks | ✅ typed mask、bits、count、first/last true/false、leading/trailing runs、index export、boolean ops、masked arithmetic helpers | `masks select bits and compression`、`mask boolean utilities and masked load` | 更高层 mask pipelines 与 policy helpers |
| Load/store | ✅ full/ptr/aligned/partial/first-N/masked load-store plus explicit prefetch and streaming-store facades | `partial load store and prefix`、`lane helpers pointer io and prefix extrema` | target-specific non-temporal store lowering |
| Arithmetic | ✅ add/sub/mul/div/mulAdd/mulSub/negMulAdd/negMulSub、explicit result-type abs-diff、complex vector helpers、scalar variants | `load arithmetic reduce and store`、`integer variants reductions and clamp`、`slice pipeline helpers`、`complex vector helpers`、bench i16/u16 absdiff kernels | more specialized fused/complex arithmetic policies |
| Saturating/wrapping int | ✅ add/sub wrap/sat plus masked wrap/sat helpers | `integer variants reductions and clamp`、u8 benchmark | wider/narrowing saturating conversions |
| Bit ops / shifts | ✅ bitwise ops、uniform/per-lane shift left/right、unsigned rotate left/right、popcount/clz/ctz | `integer variants reductions and clamp` | additional specialized bit-manipulation policies |
| Comparisons / blend | ✅ eq/ne/lt/le/gt/ge/blend | mask tests、bench filter kernels | 更完整 Zig 风格高层谓词/选择 API |
| Reductions | ✅ add/mul/min/max/and/or/xor/dot plus `reduceAddAs`/`dotAs`, compensated float reductions, and slice-level `sumSliceAs`/`dotSliceAs` wider accumulators | reduction tests、`slice pipeline helpers` | 更多 reduction policies |
| Prefix scan | ✅ add/min/max/and/or/xor | `partial load store and prefix`、`lane helpers pointer io and prefix extrema` | more specialized prefix operations |
| Shuffle / rearrange | ✅ reverse/shift/rotate/swizzle/extract/join/halves/interleave/unzip | `shuffle families` | additional high-level rearrange helpers |
| Table lookup | ✅ single/two/four-vector dynamic lookup plus byte and arbitrary-size typed table lookup | `shuffle families`、`byte table lookup`、`typed table lookup from arbitrary-size table` | more specialized table policies |
| Gather/scatter | ✅ scalar fallback gather/scatter plus masked and scaled-index variants | `gather scatter cast and dot` | platform-specialized lowering |
| Compress/expand | ✅ compress、expand、expandLoad、compressStore、mask-to-index | `masks select bits and compression`、`expand inverse of compress` | more specialized compress/expand policies |
| Cast/conversion | ✅ cast/widen/narrow/narrowWrap/narrowSat/pair promote-demote/bitCast | `gather scatter cast and dot` | more specialized conversion policies |
| Floating special math | ✅ sqrt/reciprocal/rsqrt/sin/cos/exp/exp2/log/log2/log10/floor/ceil/trunc/round | `floating special math` | 集成可配置近似 math 策略 |
| High-level Zig algorithms | 🟡 lane-wise and slice-wise map/zip/filter/partition/fold/lane-and-slice sort/argsort-index/checked-index-permutation-compose-gather-scatter/rank-transform/dense-rank/top-k/top-k-index/rank-select/median/quantile/interpolated-quantile/mode/sorted-search/equal-range/sorted-set ops/run-length encode/unique-dedupe/distinct-count/histogram/grouped-sum/group-by-map-sum/adjacent-diff/sliding-sum/mean/variance/stddev/covariance/correlation/min/max/combined-minmax/min-max-normalize/mean-variance-stddev / distance-cosine-similarity-l2-normalize-nearest-neighbor-topk-batch-score-matrix-batch-nearest-topk / covariance-correlation-linear-regression-error-metrics-r2-max-error-fused-summary / binary-classification-metrics-mcc-score-threshold-sweep-roc-auc-average-precision-calibration-summary-brier-logloss-multilabel-hamming-subset-accuracy-jaccard-micro-macro-weighted-threshold-metrics-brier-logloss-multiclass-confusion-matrix-score-row-confusion-macro-weighted-jaccard-mcc-kappa-metrics-ovr-roc-auc-ovr-average-precision-multiclass-logloss-multiclass-brier-ece-topk-accuracy-topk-hitmask-row-argmax-sparse-softmax-cross-entropy / z-score standardize / softmax/log-softmax/row-softmax/row-log-softmax/sigmoid/cross-entropy/logits-cross-entropy/sparse-logits-cross-entropy/kl-divergence/prefix-scan helpers plus fused map-filter and predicate/count/threshold-count/index-search/index-export/combined-minmax-index/extrema/reduce helpers | `map helpers`、`slice pipeline helpers` | broader composable algorithms and additional multi-stage pipelines |
| Performance benchmark | 🟡 real Highway harness + 129 kernels + 3 sizes + threshold gate + best/average statistics + baseline history | `zig build bench-gate -Doptimize=ReleaseFast -Dhighway-path=/tmp/highway`、`docs/benchmark-history.md` | 更多 kernels、targets、更多历史趋势 |
| Platform specialization | ❌ none beyond LLVM vector lowering | N/A | x86/ARM/WASM/RISC-V target-specific code paths |
| Runtime dispatch | 🟡 `DispatchTable`/`DispatchRegistry`/`DispatchedAlgorithm`, target/env/runtime feature snapshots, feature-string parser with common x86 SSE4/FMA/POPCNT/AVX-512 subfeature, AArch64 SVE2, and RISC-V VLEN diagnostic bits, Zig native target resolver based CPU probing, and nine benchmarked multi-version kernels (`f64_muladd_sum`, `i16_absdiff_sum`, `i32_clamp_sum`, `u32_filter_sum`, `u32_bitmix_sum`, `u64_bitmix_sum`, `u32_gather_stride_sum`, `u32_scatter_stride_store`, `u8_satadd_blend_store`) | `runtime dispatch table selection`、`runtime dispatch registry selection`、`dispatched algorithm call`、`target and runtime feature snapshots` tests、benchmark dispatch diagnostics | more production multi-version specialized implementations |
| Cross-architecture checks | 🟡 compile-only `check-cross` including an explicit AVX2+SSE4.1/SSE4.2+FMA+POPCNT and AVX-512 wide x86 targets plus AArch64 SVE2 and RISC-V V+Zvl256b variants, wasm32-wasi+simd128 run-on-target tests via Wasmtime, aarch64/riscv64 Linux-musl run-on-target tests via QEMU user-mode, plus native CI tests on Linux/macOS/Windows | `.github/workflows/ci.yml`、`zig build check-cross`、`zig build test-wasm`、`zig build test-qemu` | hardware-backed ARM/RISC-V performance runs and more target variants |
| Stability / release process | 🟡 pre-1.0 policy, version consistency test, release-gate, signed tag check, publish-gate, and benchmark history | `docs/api-stability.md`、`docs/benchmark-history.md`、`public version matches package metadata`、`zig build check-release-tag`、`zig build check-signed-tag`、`zig build publish-gate` | package registry publish automation |

## 当前结论

`zev` 已经覆盖了不少基础 SIMD 原语，并且当前本机真实 Highway smoke benchmark 的默认门禁通过，多个 kernel 领先或接近 Highway；但上表仍有平台特化、更多生产级 multi-version implementations、跨架构 CI、Zig 风格高层算法组件和 benchmark 统计等关键缺口。因此，当前状态不能判定为“功能和性能上全面超越 Highway”。
