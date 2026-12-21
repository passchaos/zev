# zev

> 历史原型说明。对应实现保存在 `bench/prototype.zig`，新库接口见仓库根目录的 README。下文的性能记录仅适用于旧原型。

> [Zev 目标设计：可移植 SIMD 与函数多版本编译](../docs/design.md) | 从普通 Zig 切片函数到按 CPU 选择的机器码，附 Zig 0.16 独立验证程序。设计中的 API 是提案，下文描述当前原型。

`zev` 是一个 Zig 0.16 SIMD 封装库原型：目标是用 Zig 的 comptime、`@Vector`、显式 mask 和零成本泛型，提供一个比 C++ Highway 更直接、更少宏、更容易组合的 SIMD API。

## 设计目标

- **零成本抽象**：`Vec(T, lanes)` 只是 `@Vector(lanes, T)` 的薄封装，方法均内联。
- **Zig 风格 descriptor**：`D(T, lanes)` / `FixedD(T, bits)` / `NativeD(T)` / `CappedD(T, max_bits)` / `FractionD(T, n, d)` 提供 lane type、lane count、vector、mask 的统一标签，不追求 Highway API 兼容。
- **无宏 target 选择**：`Native(T)` 使用 Zig/LLVM 对当前 CPU 的 `std.simd.suggestVectorLength`，不可用时自动退化到 1 lane。
- **强类型 mask**：mask 与数据 descriptor 绑定，支持 `select`、`toBits`、`count`、`firstTrue`/`lastFalse`、leading/trailing run counts 和 index export 等。
- **常用 SIMD 原语**：load/store、partial load/store、算术/fused ops/complex vectors、显式结果类型 abs-diff、饱和/回绕整数运算、bitwise/shift/rotate/popcount/clz/ctz、transcendental math、比较、blend、masked/wide/compensated vector/slice reduce/minmax/index and dot、prefix scan、shuffle、interleave、gather/scatter、compress store、cast/bitCast。
- **Zig 风格高层算法**：lane-level 与 slice-level 的 `map` / `zip` / `fold` / `filter` / partition / sort / argsort/index-sort / checked-index-permutation-compose-gather-scatter / rank-transform/dense-rank / top-k / top-k-index / rank-select / median / quantile/interpolated-quantile / mode / sorted-search/equal-range / sorted set ops / run-length encode / unique/dedupe/distinct-count / histogram / grouped sum / group-by map-sum / adjacent diff / sliding sum/mean/variance/stddev/covariance/correlation/min/max/combined-minmax / min-max normalize/masked-min-max-normalize / mean-variance-stddev/summary-stats/masked-summary-stats/weighted-summary-stats/masked-weighted-summary-stats / distance-cosine-similarity-l2-normalize-nearest-neighbor-topk-batch-score-matrix-batch-nearest-topk / covariance-correlation-linear-regression-error-metrics-r2-max-error-fused-summary / binary-classification-metrics-mcc-score-threshold-sweep-roc-auc-average-precision-calibration-summary-brier-logloss-multilabel-hamming-subset-accuracy-jaccard-micro-macro-weighted-threshold-metrics-brier-logloss-multiclass-confusion-matrix-score-row-confusion-macro-weighted-jaccard-mcc-kappa-metrics-ovr-roc-auc-ovr-average-precision-multiclass-logloss-multiclass-brier-ece-topk-accuracy-topk-hitmask-row-argmax-sparse-softmax-cross-entropy / z-score standardize/masked-z-score-standardize / softmax/log-softmax/row-softmax/row-log-softmax/sigmoid/cross-entropy/logits-cross-entropy/sparse-logits-cross-entropy/kl-divergence / fused `mapFilter` / prefix scan / predicate threshold counts/index search/index export/combined-minmax-index/extrema helpers，可处理非整倍 lane 的 tail。
- **显式运行时调度入口**：`runtimeTargetFeatures(io)` 通过 Zig 的 native target resolver 获取 OS/CPU feature probe 结果，并保留常见 x86 SSE4/FMA/POPCNT/AVX-512 子特性、AArch64 SVE2 与 RISC-V VLEN 诊断位，`dispatchFeaturesFromRuntime` 可驱动 `DispatchRegistry` / `DispatchedAlgorithm`。

## 快速开始

```zig
const zev = @import("zev");

const V = zev.Fixed(f32, 128); // 4 lanes
const x = V.load(input[0..]);
const y = x.mulAdd(V.splat(2), V.splat(1));
y.store(output[0..]);
```

或者使用当前目标推荐宽度：

```zig
const V = zev.Native(u32);
const mask = V.iota(0, 1).lt(V.splat(8));
const selected = V.blend(mask, V.splat(1), V.zero());
```

## Descriptor API

```zig
const D = zev.FixedD(i16, 256);
const V = D.V;
const M = D.M;

const a = D.iota(0, 1);
const b = D.splat(10);
const gt = a.gt(b);       // M
const out = gt.select(i16, a, b);
```

也可以用 Zig 风格的 descriptor 组合限制或表达相对宽度：

```zig
const Capped = zev.CappedD(u32, 128);      // target-native，但最多 128 bit
const Half = zev.FractionD(f32, 1, 2);     // target-native 的一半，至少 1 lane
```


## Complex SIMD

复数向量使用 pair-of-vectors 表示，边界可用 interleaved layout，计算保持显式 Zig 类型：

```zig
const C = zev.ComplexVec(f32, 4);
const z = C.loadInterleaved(input[0..]); // re0, im0, re1, im1, ...
const w = z.mul(z.conj());
w.storeInterleaved(output[0..]);
```

## Zig 风格 runtime dispatch

`zev` 不做隐藏的全局宏/静态初始化调度。应用可以显式收集运行时 CPU feature，
再传给自己的 dispatch registry：

```zig
const Fn = *const fn ([]const f32, []f32) void;
const registry: zev.DispatchRegistry(Fn) = .{
    .scalar = .{ .name = "scalar", .function = scalarKernel },
    .native = .{ .name = "native", .function = nativeKernel },
    .wide = .{ .name = "wide", .function = wideKernel },
};

const features = zev.dispatchFeaturesFromRuntime(f32, io, 256);
const algorithm: zev.DispatchedAlgorithm(Fn) = .{
    .registry = registry,
    .features = features,
};
algorithm.call(.{ input, output });
```

运行时 probe 使用 Zig 0.16 的 native target resolver；x86 路径会经过 CPUID/OSXSAVE
感知的检测，Linux/macOS/Windows 等受支持平台会使用 Zig 标准库已有的 OS/CPU 检测。
如果 probe 失败，`runtimeTargetFeatures` 会退回到编译目标 feature snapshot。实际的
multi-version kernel 仍需要用户或后续 zev 平台特化实现提供；仓库 benchmark harness
中已有 `f64_muladd_sum`、`i16_absdiff_sum`、`i32_clamp_sum`、`u32_filter_sum`、
`u32_bitmix_sum`、`u64_bitmix_sum`、`u32_gather_stride_sum`、
`u32_scatter_stride_store` 与 `u8_satadd_blend_store` 九个显式 multi-version 调度示例。

## 构建与验证

```bash
zig build test
zig build run
```

也可以做跨目标 compile-only 检查，并在安装 Wasmtime/QEMU 后运行 wasm32-wasi+simd128、aarch64-linux-musl、riscv64-linux-musl 测试：

```bash
zig build check-cross
zig build test-cross-compile
zig build test-wasm -Dwasm-runner=wasmtime
zig build test-qemu -Daarch64-runner=qemu-aarch64-static -Driscv64-runner=qemu-riscv64-static
zig build check-release-tag -Drelease-tag=v0.1.0
zig build check-signed-tag -Drelease-tag=v0.1.0 -Dsigned-tag-mode=diagnose
zig build release-gate -Doptimize=ReleaseFast -Dhighway-path=/tmp/highway
```

发布前的强制门禁会在测试、跨目标编译、benchmark gate、版本/tag 一致性之外，
额外要求 `git tag -v <tag>` 通过。它需要当前 checkout 中存在真实的签名 tag，
并且验证环境已经导入/信任发布者公钥：

```bash
git tag -s v0.1.0
zig build publish-gate -Doptimize=ReleaseFast -Dhighway-path=/tmp/highway -Drelease-tag=v0.1.0
```

GitHub Actions 的 tag workflow 也会执行签名验证；仓库需要配置
`RELEASE_SIGNING_PUBLIC_KEY` repository variable，内容为发布者 ASCII-armored
GPG 公钥，供 CI 导入后运行 `git tag -v`。

在还没有签名 tag 的本地分支上，只验证工具链/诊断输出时可用：

```bash
zig build check-signed-tag -Drelease-tag=v0.1.0 -Dsigned-tag-mode=diagnose
```

## 与 Highway 对比基准

仓库包含一个可复现的对比基准，用来把 `zev` 的 Zig API 与同一组 Highway 风格
C++ kernel 放在同一进程内比较。默认使用 `tools/highway_compat` 中的轻量兼容
shim，便于没有 Highway checkout 时仍能验证 benchmark harness：

```bash
zig build prototype-bench -Doptimize=ReleaseFast
```

若要对比真实 Google Highway checkout：

```bash
git clone --depth 1 https://github.com/google/highway.git /tmp/highway
zig build prototype-bench -Doptimize=ReleaseFast -Dhighway-path=/tmp/highway -- 4096 10 3
```

也可以运行多输入规模矩阵：

```bash
zig build prototype-bench-matrix -Doptimize=ReleaseFast -Dhighway-path=/tmp/highway
```

或者运行性能门禁，任一 kernel 的 `highway_over_zev` 低于阈值时失败（默认 0.90，可调到 1.0 做更严格检查）：

```bash
zig build prototype-bench-gate -Doptimize=ReleaseFast -Dhighway-path=/tmp/highway -Dbench-min-ratio=0.90
```

输出中的 `highway_over_zev` 为 `Highway 时间 / zev 时间`：大于 1 表示该 kernel
上 `zev` 更快，小于 1 表示 Highway 更快。该基准是功能/性能差距的证据入口，
不是“全面超越 Highway”的证明。

当前实现是可扩展基础版，后续可以继续加入平台特化 intrinsic、运行时 multi-version dispatch、更多 Zig 风格高层算法组件和更完整的 benchmark corpus。
