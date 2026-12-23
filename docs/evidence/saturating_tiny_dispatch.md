# Tiny-first 分派初筛：拒绝 grouped-tree / switch-tiny

基线是已发布的 **`7a8c89f46f72f5696d2d71e7616771e49c9c15ff` frontgate**，不是更早的 `3596075`。本轮不修改运行时实现。基线 95 个 `src` 文件与该提交逐字节核验一致。

## 范围与验证

两个候选只改 runtime、同型 u8/u16、饱和 tree、nativeN > 4 的分派：

- `grouped-tree`：先处理 `len <= 3`，复用原 `intTree`，再区分 native 和 short。
- `switch-tiny`：先显式区分 0/1/2/3 项，再区分 native 和 short。

各候选 ReleaseSafe/v3 sums **12/12**。没有运行新一轮全门禁、跨架构或保护页测试，因为性能初筛已经不支持采用。所有 bridge 模块显式 ReleaseFast/v3；Clang/GCC driver 与真实 Highway 对象复用前轮冻结产物，链接时使用 `-no-pie` 以支持 switch 跳转表。

LLVM 消除了 grouped-tree 的递归；switch-tiny 生成 4 项间接跳转表。两者 ordered 与长内核字节不变，但 native 入口判断由一次增为两次。不能由内核机器码一致推断耗时相同。

## 采样与主机限制

两个候选 × 两编译器 × 两布局 × P/E 核，各一个进程、16 轮，合计 **16 进程、79,872 行计时数据**。逐进程完整检查 312 个条件、轮次、迭代数、八 slot 顺序和有限正耗时；这是初筛，不是具有完整正式 metadata 的 24 进程验证，也不是置信区间。

最初全机编译退出门禁过于保守，完成第一进程后长时间等待。按用户要求，停止了**本会话自己的等待 wrapper**，保留已完成数据，其余进程改为依据线程放置快照选择较空闲物理核，避开繁忙核及 SMT 同胞后绑核运行。未停止、迁移或修改其他任务。

最终仍选到 P 核 CPU4（同胞 CPU5）和 E 核 CPU24。15 个新进程各保存前后线程快照，最早完成的一个保留原启动快照；全部不采集完整参数或环境。CPU 最近位置与累计利用率只是选择提示，不是瞬时空闲证明。没有预留核、持续隔离或对共享缓存、频率、带宽的保证。因此保留异常数据，**不把异常归因于编译干扰，也不把这批数据作为新实现发布依据**。

## 完整初筛结论

比值 >1 有利于候选；每轮取 `min(old,A/A)/new`，进程内中位数，再在各组条件上取几何平均。以下范围跨类型、编译器与核类型，两布局均保留。

| 候选 | tiny 0–3 项组 | native 以下 short 组 | native–33 项组 |
|---|---:|---:|---:|
| grouped-tree | 1.155–1.524× | 0.880–1.024× | 0.861–0.999× |
| switch-tiny | 1.110–1.568× | 0.765–1.016× | 0.813–0.999× |

不能用 tiny 收益掩盖以下退化：

- grouped-tree，Clang/primary/E24：u8/24/zero **0.394×**；u8/31/zero 增加 **5.620 ns**；u16/23/sparse1 **0.453×**、增加 **6.758 ns**。
- switch-tiny，GCC/reversed/E24：u16/18 的三种输入均约 **0.388×**，最多增加 **7.333 ns**。
- 除这些极端条件外，P 核多个 short/native 整组也明显退化。即使极端条件没有复现，也不能由 tiny 改善推断该取舍值得采用。
- A/A 范围：grouped-tree **0.761–1.095**，switch-tiny **0.901–1.089**。A/A 接近一不能排除共享慢状态；没有硬件计数器证据确定原因。

**决定：拒绝这两个候选，不升级正式测试或 24 进程矩阵。** 保留全部结果，不覆盖原始负面数据。已发布运行时仍是 frontgate。后续方向是保留 native-first 入口，仅研究其后的 tiny 分派，而不是重复已失败的 tiny-first 形状。

## 证据与复算

[精简归档](saturating_tiny_dispatch/experiments.tar.gz)包含候选/基线源码、对象、8 个 ELF、复用的 driver/Highway 对象及协议源码、测试日志、完整 CSV、静态审计与主机观察。省略 Zig cache 和历史归档，见 `OMITTED.md`。

```sh
sha256sum --quiet -c SHA256SUMS
python3 -B analyze_screen.py screening protocol/summarize.py | diff - screening/analysis.txt
python3 -B protocol/exploratory_summarize.py screening | diff - screening/summary.txt
sha256sum --quiet -c SHA256SUMS
```

目录内最初 `REPORT.md` 是性能采样前的静态交接；最终状态以 `DECISION.md` 为准。脚本中的绝对路径是当时执行记录，归档分析按上述相对路径复算，无须恢复原临时目录。
