# x86 真实文档扫描负载的端到端对照：Zev 1.90× 最快 Highway / 2.22× 最快 Fearless

## 1. 这是什么负载

冻结的真实文档行扫描（ICUZ `countStarts` 契约：统计 UTF-8 codepoint 起始字节，不校验 UTF-8）。
语料是仓库内的 `docs/evidence/count_corpus/`：训练集 514 次行调用 / 43,434 字节（design/intrinsics
文档），独立验证集 149 次行调用 / 11,483 字节（README 与真实负载文档），**两组不相交**。

与单内核微基准的区别：这不是隔离的循环调用，而是把「文档 → 逐行扫描 → 累计结果」整条路径按
真实长度分布回放，每行都经过完整具名 Plan（含按长度选档与实际函数地址绑定），
因此它测的是**库级端到端成本**，包含分发与调用开销。

## 2. 三平台外对照的设置

pinned Highway `cf2ce3b1`（Clang 21，`static`/`dynamic`/`native` 三档目标）与 pinned Fearless
`a0fac979`（Rust，`static`/`dynamic`）都在本机按同契约编译；Zev 侧同时测量
`scalar_inline`、`fixed32_inline`、`baseline_inline`、`baseline_object`、`specialized_object`、
`native_inline` 与三种 Plan 路径。验证阶段跑 **5 个独立进程**，每进程 28 轮正反交替，原始样本与
`summary.json` 归档于 [count_x86_end_to_end.tar.gz](count_x86_end_to_end.tar.gz)。

复现：

```sh
PATH=/usr/lib/llvm-21/bin:$PATH python3 tools/calibrate_count.py \
  --highway /home/passchaos/Work/highway \
  --fearless /tmp/zev-extreme-foreign/fearless_simd \
  --output /tmp/zev-count-cal \
  --zig /home/passchaos/tools/zig-x86_64-linux-0.16.0/zig --rounds 28
```

## 3. 验证集结果（5 个独立进程的逐进程中位耗时与逐进程配对比值）

下表独立重算自归档 `summary.json` 的全部 5 个验证进程（每进程 28 轮；未绑核，故 5 个进程跨越
i9-13900K 的 P 核与 E 核，括号内为 5 进程 `[min, max]` 范围；对外比值先在**同一进程内**做配对
`bestForeign / Zev`，再跨 5 个进程取中位数与范围）：

| 路径 | 5 进程中位 ns `[min, max]` | 相对最快 Highway（5 进程配对中位） | 相对最快 Fearless（5 进程配对中位） |
|---|---:|---:|---:|
| Zev `specialized_object` | **531.5** `[472.8, 886.3]` | **1.897×** `[1.508, 1.919]` | **2.218×** `[1.906, 2.235]` |
| Zev `native_inline` | **508.5** `[472.6, 891.7]` | **1.897×** `[1.697, 1.915]` | **2.214×** `[2.145, 2.236]` |
| Zev `plan_available` | **532.8** `[473.5, 886.2]` | **1.894×** `[1.500, 1.914]` | **2.213×** `[1.896, 2.232]` |
| Zev 16 字节 `plan_planned` | 614.4 `[589.7, 1156.1]` | 1.495× `[1.404, 1.549]` | 1.775× `[1.704, 1.791]` |
| Zev `baseline_inline` | 747.1 `[716.2, 1402.9]` | 1.205× `[1.200, 1.214]` | 1.405× `[1.403, 1.523]` |
| Zev `plan_baseline` | 805.1 `[796.6, 1472.2]` | 1.126× `[1.072, 1.151]` | 1.323× `[1.316, 1.354]` |
| Zev `baseline_object` | 862.5 `[782.8, 1472.9]` | 1.146× `[1.001, 1.158]` | 1.338× `[1.264, 1.350]` |
| Zev `fixed32_inline` | 1,530.6 `[1491.9, 2853.3]` | 0.587× `[0.578, 0.602]` | 0.691× `[0.686, 0.731]` |
| Zev `scalar_inline` | 4,233.9 `[4122.7, 7918.6]` | 0.212× `[0.209, 0.218]` | 0.250× `[0.248, 0.265]` |
| **Highway `native`（最快）** | 896.8 `[862.9, 1693.9]` | — | 1.169× `[1.156, 1.264]` |
| Highway `dynamic` | 1,198.5 `[1062.5, 1996.7]` | 0.844× `[0.718, 0.851]` | — |
| Highway `static` | 1,750.1 `[1547.8, 3231.9]` | 0.524× `[0.512, 0.558]` | — |
| **Fearless `dynamic`（最快）** | 1,090.5 `[1048.7, 1970.4]` | 0.855× `[0.791, 0.865]` | — |
| Fearless `static` | 1,649.5 `[1546.3, 3070.4]` | 0.552× `[0.544, 0.564]` | — |

**结论一：在真实文档扫描负载上，即使跨 5 个涵盖 P 核与 E 核的独立进程，Zev 的直接内核与
`plan_available` 路径仍是本机最快 Highway 的 1.89–1.90×（全进程 1.50–1.92×）、最快 Fearless 的
2.21–2.22×（全进程 1.90–2.24×）。** 这是库级（含分发与调用）数字，不是内核微基准。

## 4. 冻结策略复核：`retain conservative default` 在 x86 上同样成立

`tools/calibrate_count.py` 在训练集上选中 **`chosen_threshold = 16`**（16 字节分界），并以
`specialized_object` 为「最佳合法对照」，然后用**未参与拟合**的验证集做五进程配对 bootstrap
（2,000 次重采样）：

- 相对 baseline Plan：**1.338×**，95% 区间 `[1.273, 1.353]`
- 相对最佳合法对照（`specialized_object`）：**0.803×**，95% 区间 `[0.767, 0.931]`
- `critical_regressions_over_3pct: []`；`promote: false`；`default_library_policy_changed: false`

原因清晰：16 字节 `plan_planned`（5 进程中位 614.4 ns）仍比直接调用 `specialized_object`
（531.5 ns）慢约 **19.7%**（配对中位 `0.803×`），因为对 149 条短行的 11 KiB 文档扫描而言，
每次行调用多出一次长度阈值分派判断与间接跳转是纯开销。因此最终决定与既有冻结策略一致——
**保留保守默认，不把长度门限 Plan 分派提升为默认**。

## 5. 与既有记录的差异

`docs/evidence/count_calibration.md` 记录的是 Apple AArch64 上的一次同类标定（训练集选中 32 字节、
`native_inline` 522.79 ns、相对最佳合法对照 0.880、同样 `retain conservative default`）。
本批是**同一负载契约在本机 x86-64 上的独立测量**，训练集选中 16 字节，结论方向一致（长度分派亏损、
保守默认成立），并补齐了 `highway_static/dynamic/native` 与 `fearless_static/dynamic` 五条真实外对照。

## 6. 局限（不夸大）

- 这是冻结的文档行扫描语料，**不是生产 ICUZ 的调用 trace**；真实部署的调用分布、I/O 与冷启动未覆盖。
- 5 个验证进程遵循 `calibrate_count.py` 原脚本未绑定 CPU 核，因此单进程耗时范围跨越 P/E 核（例如
  `specialized_object` 472.8–886.3 ns）；同进程内的配对比值把核型因素对消，但仍保留约 1.51–1.92× 的核间差。
- 外对照是「同一契约下的独立实现」，Highway/Fearless 侧均已编译并纳入各自最快的本机档位
  （`highway_native` / `fearless_dynamic`）。
- 只测了 x86-64 本机（i9-13900K），未覆盖其他微架构。
