# 有界中段普通宽化累加：初筛拒绝

本轮只研究一个候选 `bounded-medium`，运行时基线仍为 **`7a8c89f` frontgate**。源码快照来自 `6fca2ab`（其后仅文档变化）；未使用工作区他人的位图改动。

## 不同于之前的方向

不是再调整 tiny 分派或短块尾读取，而是在共享 `saturating.sum` 的 **N <= len < 17*N** 区间替换完整块运算：

- u8：每个 native block 宽化归约到 u32，实际 v3 汇编使用 `vpsadbw`，累加块结果。
- u16：每个 native block 宽化到 u32 lane，普通累加，最后统一水平归约。
- 两者精确扫描标量余项，最后一次 clamp；无数据相关提前退出。
- 长于截止的输入保留原四路饱和源码。tiny、short、native 首分派源码不变。

`17*N` 是未校准的实验边界，不是最佳阈值。最大的整个和 u8 为 277,185、u16 为 35,585,505，均可用 u32 表示。完整块及尾部不重叠、不遗漏、不越界。共享 helper 变化意味着 **ordered 和 long tree 两个 API 都受影响**。

候选增加独立 `saturating_medium.zig`，只在隔离源码中存在，未加入发布库。实际 ordered specialization 从 u8 576 B/u16 608 B 增长到 962 B/1122 B；u16 寄存器保存还被移动到入口。不能以某些源码保持不变为由断言性能无回退。

## 最小正确性验证

| 项目 | 实际结果 |
|---|---:|
| ReleaseSafe/v3 sums | **12/12** |
| ReleaseSafe / ReleaseFast v3 保护页 | 各 **4/4** |
| 新增 native-relative 边界测试 | **1/1** |

新增边界覆盖 N..17*N+1 的相关边界、逐 lane、全部起点余数、全最大值和饱和阈值，两 API 都验证。桥对象 root/old/candidate 全部显式 Fast/v3；编译绑定 CPU24,25，没有等待全机停止编译。本轮没有重复跨架构/full-suite/非法转换负例，也未达到正式发布门禁。

## 八进程初筛

Clang/GCC × primary/reversed × P4/E24，各一进程、16 轮，共 **8 进程、39,936 行数据**。同 ELF 的 old/A/A/new 和真实 Highway 五个 full-scan 实现，复用原 driver/Highway 对象。新旧桥对象 SHA256：

```text
fce11d1960f89b66e8ed3e38b0835731d2b58570291c7ef4b9eb28d1ee4ccc62
```

每进程采样前后核验 ELF 哈希；原始 CSV 哈希、完整 312 条件 × 16 轮、迭代数和八 slot 顺序均验证通过。通过线程放置快照选择物理核并绑定；不阻塞其他核的编译，也不干预其他任务。记录仅进程身份和资源字段，不采集完整参数或环境。核没有预留，快照不是持续监控，仍可能受共享缓存、频率、带宽影响。

按每轮 `min(old,A/A)/new`，进程内中位数、组内几何均值；比值大于一才有利于候选。以下范围跨编译器、核类型，两布局均保留，不是置信区间或业务权重。

| 类型 | native 边界组 | 63–257 项组 |
|---|---:|---:|
| u8（native 32–33） | 0.970–1.157× | **0.856–0.926×** |
| u16（native 16–33） | 1.049–1.097× | **0.794–0.834×** |

部分一两个向量的边界受益，但目标中段全部分组退化：

- GCC/reversed/E24/u16/257：三种输入约 **0.514–0.515×**，最多增加 **6.598 ns**。
- tiny/short 源码未改也不能声称性能不变：GCC/reversed/E24/u8/4 的 zero/sparse1 约 **0.297×**，增加约 **6.681 ns**。没有额外复测确定原因，保留原始异常，不归因于编译或特定硬件效应。
- 最长输入单条件最大增加 **116.031 ns**；长组范围 **0.985–1.004×**。A/A 范围 **0.905–1.116**，不能用 A/A 接近一排除共享慢状态。

**拒绝此候选，不跑正式 24 进程矩阵，不继续扫描截止参数。** 现有证据不支持采用；下一方向转向现有跨类型 wrapping API 的宽累加，避免在饱和分派布局上持续试错。未宣称比较所有合法算法或全面超越业界最佳。

## 证据

[归档](archives.md) (`saturating_medium/experiments.tar.gz`)包含基线/候选源码、边界 fixture、对象/4 个 ELF、测试/保护页日志、完整原始数据及 placement 观察。`historical-medium.json` 是候选形成前对旧数据的描述性分析，不是新测量或本轮官方配对结果；`RESEARCH.md` 是初筛前交接，最终决定以上文及归档 `DECISION.md` 为准。缓存和历史归档不重复嵌套。

```sh
sha256sum --quiet -c SHA256SUMS
python3 -B analyze_screen.py screening protocol/summarize.py | diff - screening/analysis.txt
sha256sum --quiet -c SHA256SUMS
```
