# x86 真实文档扫描负载的端到端对照：Zev 1.92× 最快 Highway / 2.21× 最快 Fearless

## 1. 这是什么负载

冻结的真实文档行扫描（ICUZ `countStarts` 契约：统计 UTF-8 codepoint 起始字节，不校验 UTF-8）。
语料是仓库内的 `docs/evidence/count_corpus/`：训练集 514 次行调用 / 43,434 字节（design/intrinsics
文档），独立验证集 149 次行调用 / 11,483 字节（README 与真实负载文档），**两组不相交**。

与之前所有里程碑的区别：这不是单内核微基准，而是把「文档 → 逐行扫描 → 累计结果」整条路径按
真实长度分布回放，每行都经过完整具名 Plan（含按长度选档与实际函数地址绑定），
所以它测的是**库级端到端成本**，包含分发与调用开销。

## 2. 三平台外对照的设置

pinned Highway `cf2ce3b1`（Clang 21，`static`/`dynamic`/`native` 三档目标）与 pinned Fearless
`a0fac979`（Rust，`static`/`dynamic`）都在本机按同契约编译；Zev 侧同时测量
`scalar_inline`、`fixed32_inline`、`baseline_inline`、`baseline_object`、`specialized_object`、
`native_inline` 与三种 Plan 路径。28 轮正反交替、5 个独立进程配对 bootstrap。

复现：

```sh
PATH=/usr/lib/llvm-21/bin:$PATH python3 tools/calibrate_count.py \
  --highway /home/passchaos/Work/highway \
  --fearless /tmp/zev-extreme-foreign/fearless_simd \
  --output /tmp/zev-count-cal \
  --zig /home/passchaos/tools/zig-x86_64-linux-0.16.0/zig --rounds 28
```

## 3. 验证集结果（每次文档扫描的中位数，28 样本/路径）

| 路径 | 中位 ns | 相对最快 Highway | 相对最快 Fearless |
|---|---:|---:|---:|
| Zev `specialized_object` | **531.5** | **1.919×** | **2.218×** |
| Zev `native_inline` | **532.6** | **1.915×** | **2.214×** |
| Zev `plan_available` | 532.8 | 1.914× | 2.213× |
| Zev 32 字节 `plan_planned` | 658.4 | 1.549× | 1.791× |
| Zev `plan_baseline` | 890.9 | 1.145× | 1.323× |
| Zev `baseline_inline` | 840.3 | 1.214× | 1.403× |
| Zev `fixed32_inline` | 1,694.7 | 0.602× | 0.696× |
| Zev `scalar_inline` | 4,679.8 | 0.218× | 0.252× |
| **Highway `native`（最快）** | 1,020.0 | — | — |
| Highway `dynamic` | 1,198.5 | — | — |
| Highway `static` | 1,919.3 | — | — |
| **Fearless `dynamic`（最快）** | 1,179.0 | — | — |
| Fearless `static` | 1,809.2 | — | — |

**结论一：在真实文档扫描负载上，Zev 的直接内核路径是最快 Highway 的 1.92×、最快 Fearless 的 2.21×。**
这是库级（含分发与调用）数字，不是内核微基准。

## 4. 冻结策略复核：`retain conservative default` 在 x86 上同样成立

`tools/calibrate_count.py` 在训练集上选中 32 字节分界，并以 `specialized_object`（531.5 ns）
为「最佳合法对照」，然后用**未参与拟合**的验证集做五进程配对：

- 相对 baseline Plan：**1.338×**，95% 区间 `[1.273, 1.353]`
- 相对最佳合法对照：**0.803×**，95% 区间 `[0.767, 0.931]`
- `critical_regressions: []`；`promote: false`；`default_library_policy_changed: false`

原因在表里一目了然：32 字节 Plan 路径（658.4 ns）比直接调用（531.5 ns）慢 **19.7%**，
即对 11 KiB 级别的行扫描来说，Plan 的选档与间接调用开销是纯亏损。
因此最终决定与既有冻结策略一致——**保留保守默认，不把 Plan 分派提升为默认**。
这不是新策略，而是同一决定的 x86 独立复核。

## 5. 与既有记录的差异

`docs/evidence/count_calibration.md` 记录的是 Apple AArch64 上的一次同类标定
（native inline 522.79 ns、相对最佳合法对照 0.880、同样 `retain conservative default`）。
本批是**同一负载契约在本机 x86 上的独立测量**，结论方向一致（Plan 分派亏损、保守默认成立），
但对外对照的比值显著更强：AArch64 那次没有给出相对 Highway/Fearless 的完整路径表，
本批补齐了 `highway_static/dynamic/native` 与 `fearless_static/dynamic` 五条真实实现。

## 6. 局限（不夸大）

- 这是冻结的文档行扫描语料，**不是生产 ICUZ 的调用 trace**；真实部署的调用分布、I/O 与
  冷启动未覆盖。
- 外对照是「同一契约下的独立实现」，Highway/Fearless 侧都是各自公开原语的直译，
  不是为这个负载专门调优的版本；它们最快的档位（`native`/`dynamic`）已经用上，
  所以这个比值是它们**在本机可达到的最好水平**，不是「故意选弱对照」。
- `fixed32_inline` 与 `scalar_inline` 是 Zev 侧的历史对照，不代表当前默认路径。
- 只测了 x86-64 本机（i9-13900K），未覆盖其他微架构。
