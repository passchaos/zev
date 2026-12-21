# Hetu 词向量均值的真实库对照

本批补齐设计 §7.2 的 lexical 对照。所有实现接受 BF16 权重、token ID 和列数；每列按 token 顺序在 f64 中累加，除以 token 数，转换为 f32 后按 BF16 nearest-even 舍入。错误几何形状在写入前返回 0。输入和输出不重叠。

Highway `63b07a61fa8db942df81ef573bff4400c5442986` 和 Fearless `a0fac979d4c859921e0b337496445494cc1167a6` 使用真实库实现。Highway 跨列使用 `CappedTag<double, 8>`；Fearless 使用 `S::f64s`。两个适配器通过栈上转换缓存加载 BF16，保持每列的累加次序。Clang 显式使用 `-fno-fast-math -ffp-contract=off`，Rust 不启用 fast-math，Zev 与独立标量参考使用 strict 浮点模式。这是同契约适配器比较，不代表任一库所有可能实现的最佳成绩。

## 正确性与调用路径

每个独立进程在计时前验证 8,580 组输入，14 条路径分别对照独立标量参考：

- 宽度 0–33、8 个元素对齐偏移、6 种 token 数和重复 ID。
- 有抵消的顺序累加、正负零、次正规数、舍入边界、无穷和 NaN。
- 全部 65,536 个 BF16 位模式，包括 signaling NaN 的符号和 payload。
- 越界 token、非完整行、空权重、空 token、输出过短和零宽度；输出及前后哨兵不得改变。

路径为 `scalar_inline`、`fixed8_inline`、`baseline_inline`、同一真实对象的 `baseline_object`/`specialized_object`、预解析 `plan_baseline`/`plan_available`/`plan_planned`、host-only `native_inline`、Highway static/dynamic/native 和 Fearless static/dynamic。固定宽度对照为 8 列，不沿用字节计数的 fixed32 标签。

对象地址取自真实 sealed Plan，未使用合成特性。每次计时批量检查返回值，并在计时后逐位验证完整输出及哨兵。内联循环使用带 memory clobber 的指针屏障，每轮都读取输入并写入输出。统计工具要求每条 lexical sample 有输出验证记录。

## 采样结果与限制

Apple M5 Pro / macOS；原版 Zig 0.16 的 CPU 查询仍返回 apple_m1 模型，完整特性及编译器版本保留在归档中。Highway 动态入口报告 NEON_BF16。18 种形状各启动 3 个独立进程，每进程 28 轮，14 条路径旋转并交替正反交错。共 54 份进程记录、21,168 个计时样本，每份分别报告中位数、p95 和 2,000 次配对 bootstrap 的 95% 区间。

下表为三个独立进程各自中位数的中位数，单位 ns/call。它是描述性汇总，完整配对区间保留在 [summary.json](comparison_lexical/summary.json)。

| 列数 × token 数 | Zev fixed8 inline | Zev native inline | 基线 Plan | available Plan | Highway native | Fearless dynamic |
|---|---:|---:|---:|---:|---:|---:|
| 1 × 1 | 5.86 | 7.88 | 5.29 | 5.25 | 1.65 | 1.99 |
| 8 × 3 | 3.85 | 42.96 | 42.97 | 42.97 | 42.97 | 9.07 |
| 9 × 3 | 12.11 | 22.83 | 42.97 | 42.99 | 42.98 | 10.51 |
| 768 × 32 | 1,952.43 | 27,732.07 | 27,625.00 | 27,636.93 | 27,529.79 | 5,288.64 |
| 1024 × 64 | 5,583.25 | 71,156.25 | 71,146.00 | 71,146.00 | 71,145.75 | 18,218.75 |
| 8192 × 4096 | 17,119,812.50 | 54,033,458.00 | 54,326,875.00 | 54,422,208.50 | 53,972,354.50 | 56,530,229.00 |

`arm_i8mm` 对象相对当前基线没有稳定收益。768×32 的三个进程 Plan 配对区间都包含 1；大工作集同样如此。零宽度还存在退化。因此该候选没有获得默认性能分界，planned Plan 继续选择 base。

当前普通 native/Plan 在中等规模明显落后于 Fearless，而显式 fixed8 在部分形状明显更快。这说明跨列宽度和内核体本身值得进一步优化；仅重编为更高档位没有解决当前成本。固定宽度结果还不包含可部署新 Plan 的完整调度成本，不据此切换默认算法。

最大形状的权重表及实际选中行工作集均为 64 MiB；本机报告 L1D 64 KiB、L2 8 MiB，没有报告 LLC 容量，因此记为大工作集，不声称证明超过所有末级缓存。输入仍是合成权重和确定性 token ID；冻结真实 Hetu 调用分布复验、关键形状退化门槛及默认准入为 `not_run`。采样在共享开发机串行执行，没有暂停其他进程；编译在正式采样前结束。

## 体积、审计与归档

host-only 比较程序 `.text` 为 477,204 字节，包含三套库。独立 Zev direct/runtime 消费程序分别为 239,472 / 242,776 字节，runtime 增量为 3,304 字节；Plan 为 200 字节，direct Plan 为 0 字节。两个独立消费程序均真实执行，内核对象和最终基线/专用路径 ISA 审计通过，见 [isa-direct.json](comparison_lexical/isa-direct.json) 和 [isa-runtime.json](comparison_lexical/isa-runtime.json)。

独立审计不将 Highway/Fearless 的动态多版本代码或 host-native 比较对象归入 Zev 部署基线。整个 host-only 比较程序没有获得可移植发行二进制的 ISA 审计结论。

[environment.json](comparison_lexical/environment.json) 记录全部命令、构建耗时、CPU/cache 查询、Cargo lock、输入源码摘要、外部 archive 摘要和不可变比较程序 SHA-256。Zig 构建及两个消费程序审计耗时合计约 22.57 秒，本次使用已存在的隔离缓存，不计为完整冷构建成绩。原始 gzip 成员无损收于 [samples.tar.gz](comparison_lexical/samples.tar.gz)，保留压缩前后摘要。

比较程序 SHA-256：`6836e885646bde835653a462a7309213b2be525c7e189e5c05f8fdc4600febc9`。

## 复现

```sh
python3 tools/benchmark_workloads.py --workload lexical \
  --highway /path/to/highway --fearless /path/to/fearless_simd \
  --output /tmp/zev-lexical --rounds 28 --processes 3 \
  --audit-python /path/to/python-with-instruction-decoder
python3 tools/check_lexical_evidence.py
python3 tools/check_lexical_evidence.py --check-sources # 验证当前源码仍与采样摘要一致
python3 tools/test_comparison_stats.py
```

归档检查重新计算全部样本矩阵、返回值、输出验证记录、配对区间、独立进程覆盖、同一 build_id 和默认基线决定。第三方库只用于开发期对照，不进入 Zev 运行时依赖。
