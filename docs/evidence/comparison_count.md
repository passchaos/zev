# 同一计数契约的真实库对照

本批覆盖设计 §7.2 的调用路径、交错采样、冷启动、体积和构建时间。输入是合成原始字节，所有实现统计非 UTF-8 续字节；不进行 UTF-8 校验。真实调用分布复验、词向量/CRC/Huffman 的性能交付尚未完成，因此本批不提升任何性能 case 为默认策略。

首轮包含 13 个路径；当前另加 `plan_planned`，共 14 个。NEON 实现最终保留为明确的 `arm_neon`/`countOptimized` 候选，默认清单没有 `prefer_from`，原 `countStarts` 与通用 `Mask.count` 保持原实现。[comparison_count_policy/](comparison_count_policy/) 的 64 字节分界只供离线实验，不是发布策略。

## 对照路径

| 路径 | 内核与调用边界 |
|---|---|
| scalar_inline / fixed32_inline | 独立逐字节源码、ICUZ 风格固定 32 lane；编译器仍可优化源码 |
| baseline_inline | 目标基线中的普通 countStarts，允许内联 |
| baseline_object | 从真实解析后的 Plan 取出的基线 C ABI 函数地址 |
| specialized_object | 从真实 available Plan 取出的同一个专用对象地址 |
| plan_baseline / plan_available | 各自预解析计划的普通具名方法 |
| plan_planned | 清单中具有明确分界的完整计划，用于离线校准与复验 |
| native_inline | 同一普通计数内核，在 host native 对象内部循环，单次批量 C 调用 |
| highway_static / highway_dynamic / highway_native | 真实 Highway 的静态、动态与 host native 静态版本 |
| fearless_static / fearless_dynamic | 真实 Fearless 的平台基线入口与缓存 Level 后的 dispatch |

直调对象与 Plan 没有分别重编译内核体，也没有使用合成 CPU 证据。Highway/Fearless 均使用真实源码，没有兼容 shim。Fearless 泛型函数按官方 `MANUAL_INLINING.md` 使用 `inline(always)`，入口进入正确的 target-feature 边界。

源码版本：Highway `63b07a61fa8db942df81ef573bff4400c5442986`；Fearless `a0fac979d4c859921e0b337496445494cc1167a6`。本机为 Apple M5 Pro；Zig 0.16 的 native 查询返回 `apple_m1` 模型，完整解析特性另外记录。Clang 21 与 Rust 1.99/LLVM 23 是不同编译器，结果包含编译器差异，不能全部归因于库抽象。

## 采样与校验

每个进程先验证 24960 组输入（64 个偏移 × 130 个长度 × 混合/全续字节/全起始字节），13 个路径逐一对照独立 oracle。计时迭代的总结果也要一致。

每个规模 26 轮，每轮所有路径交错执行，轮次旋转并交替正反顺序。四次预热；批量迭代按基线实测适配至约 200µs。指针优化屏障带内存 clobber，结果被消费，避免内联路径将整个重复计算移出循环。

14 路径版本默认使用 28 轮，以完成两次完整位置旋转。分界通过隔离构建入口中的 comptime 常量提供；64→128 的实验在隔离本地缓存中证明全部内核对象复用，记录见 [cache_validation.json](comparison_count_policy/cache_validation.json)。产物按 SHA-256 另存不可变副本。

每个进程单独记录首次 resolve，之后的未缓存 resolve 另外采样，不摊进热调用。报告中位数、p95、样本数与 2000 次配对 bootstrap 的 95% 区间。工具检查采样矩阵完整性、真实顺序和校验和；6 项统计自检通过。

另用预构建的旧/新二进制做 7 组独立进程交错：偶数轮 AB，奇数轮 BA。采纳检查保留全部原始样本及任何关键输入的可重复 >3% 退化。候选探索与有编译重叠的诊断数据不会计为合格复验。

覆盖 0/1 字节、16/32/64/128/512 边界两侧、4 KiB、32 KiB、256 KiB、2 MiB、32 MiB 与 64 MiB。macOS 报告 L1D 64 KiB、L2 8 MiB，未报告 LLC 容量；64 MiB 行记录为大工作集，不声称已证明超过所有末级缓存。

## 原始结果与负证据

[comparison_count/](comparison_count/) 是原实现的 24 规模结果。原 Plan 与同对象直调的开销较小，长输入上的计数落后于 Highway/Fearless，额外 arm_i8mm 对象没有稳定收益。

- [comparison_count_candidate/](comparison_count_candidate/) 与 [comparison_count_ab/](comparison_count_ab/)：字节归约写法被 LLVM 重新变成位打包，未形成可靠收益，未采用。
- [comparison_count_neon/](comparison_count_neon/) 与 [comparison_count_neon_ab/](comparison_count_neon_ab/)：固定 x0 的 UADDLV 候选长输入改善，但短输入退化；交错过程中早期存在编译重叠，保留为诊断，未采用。
- [comparison_count_neon_register/](comparison_count_neon_register/)：更改标量寄存器分配的探索。通用 Mask 内的汇编还影响常量谓词折叠，未采用全局替换。
- [comparison_count_final/](comparison_count_final/) 与 [comparison_count_final_ab/](comparison_count_final_ab/)：明确的 NEON 计数内核长输入稳定改善，0/1 字节仍退化，完整门槛拒绝该版本。
- [comparison_count_short/](comparison_count_short/)：短输入直接标量回退的后续验证；最终采纳以独立交错复验为准。

所有原始 NDJSON 无损压缩为 `.gz`，记录压缩前和压缩后的 SHA-256。各目录的 `environment.json` 记录编译器、源码版本、完整命令、构建时间、产物摘要、原始 CPU/cache 查询与 `.text`。独立 direct/runtime 消费程序还记录 Plan 大小和 `.text` 增量，避免把整个外部库基准的体积归因于 Zev。

每个目录将原始 gzip 成员收在 `samples.tar.gz` 中，逐字节核对后移除重复散文件。成员的原始/压缩摘要仍在 summary 中。独立文档行负载已冻结为 [count_corpus/](count_corpus/)，训练与复验使用不相交来源；尚未执行该冻结负载的完整计划复验。

## 复现

```sh
python3 tools/benchmark_workloads.py \
  --highway /path/to/highway --fearless /path/to/fearless_simd \
  --output /tmp/zev-comparison --rounds 26 --sample-ns 200000
python3 tools/compare_bench_binaries.py \
  --original /path/to/original --candidate /path/to/candidate \
  --output /tmp/zev-comparison-ab --pairs 7
python3 tools/test_comparison_stats.py
```

流程只测量当前 host，不运行交叉产物。构建依赖是 Clang、Cargo 和原版 Zig；第三方库只供开发期对照，不进入 Zev 的运行时依赖。基准进程没有修改其他进程状态。
