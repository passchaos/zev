# 未采纳：小 lane wrapping 尾部展开

基线：`b9dcc9673e16d7fa777cef440c4db816e12b507e`。**本轮候选全部未采纳，发布实现没有改变。** 初筛收益没有在更完整的布局/核心验证中抵消负结果；保留数据用于后续分析，而不是只报告成功实验。

## 候选及正确性

在 `src/reduce/wrapping.zig` 的完整向量循环后，已知 `0 <= src.len-offset < D.N`。比较四种不要求 padding 的候选：

- `tails`：`D.N <= 4` 时，展开最多三项独立检查和 `+%` 标量尾读；宽 vector 保留循环。
- `pairs`：相同 lane 限制下，先处理完整两项，再处理可选的一项。
- `unrolled`：小于四个向量时，直接展开 1/2/3 个完整块，其他路径不变。
- `bounded`：用可表示 `0…D.N-1` 的整数类型表达余量上界，仍保留标量尾循环。

四种初筛都通过每进程 37,680 次独立 unsigned oracle 比较。`tails` 还执行：baseline Debug/ReleaseFast、v3 ReleaseSafe 的 sums 各 **9/9**；AArch64 与大端 PowerPC64 ReleaseSafe QEMU 各 **9/9**；隔离树的 v3 ReleaseSafe/ReleaseFast 归约保护页各 **4/4**。参考、所有短长度、八种整数及页边界测试复用上一轮已提交 fixture。`pairs` 的进一步验证限于正式 benchmark oracle；未采纳后不再重复扩大功能门禁。

## 正式复验及拒绝理由

对 `tails` 和 `pairs` 各进行 40 个独立进程：Clang/GCC × P4/E24 × 两布局 × 五进程，十二轮平衡六个 slot。输入、三种真实 Highway 对手、同 ELF/单计时循环和严格矩阵/哈希汇总方法沿用[上一轮](wrapping_sums.md)。筛选使用 P6/E18，未混作正式数据。

以下比值为旧 Zev / 候选，超过一有利于候选。几何均值仅概括所列长度与两布局，不代表所有工作负载：

| 候选 | 16–33 项几何均值范围（四个编译器/核心组） | Clang/E 的 65,535–65,537 项 |
|---|---:|---:|
| tails | 1.078–1.083× | 0.945–0.985× |
| pairs | 1.081–1.115× | 0.844–0.987× |

短输入的负结果更明显：`tails` 的 reversed/E 长度 12 约 0.632–0.650×，增加约 1.63 ns；`pairs` 的相同条件约 0.600–0.619×，增加约 1.87 ns。`pairs` Clang/primary/E 长度 7 聚合结果还出现约 0.438×、增加 4.19 ns。对 Highway 的多数短条件仍未领先。未用几何均值掩盖这些条件，也没有用固定长度特例追逐本机布局。

因此不采纳两种候选，不据初筛约 10% 的局部收益改变公共实现。所有正式数据、逐进程短输入中位数和负结果均保留；性能范围不是置信区间。

## 上一轮慢状态的进一步限定

对[上一轮](wrapping_sums.md)的原始数据与机器码进行只读分析：GCC/Clang 及两种布局下，Zev 新归约的 545 字节有效函数体逐字节相同（SHA256 `afeaa645d27f5d081f4296163d0b71a443a07e90ccae4fd61ada29c007588e99`）。GCC 编译的是计时器和 Highway，不是 Zig 函数。GCC 计时循环及链接地址不同，确有不同的取指边界，但同一 ELF/长度在不同进程会出现快/慢状态，不能用静态对齐单独解释。

例如上一轮 GCC/E primary 长度 9，新版进程中位耗时分别约 8.475、2.936、8.911 ns；reversed 长度 10 分别约 8.802、8.619、3.343 ns。部分进程的 Zev 与三个 Highway 实现会同时变慢；另一个独立批次甚至出现旧 A/A 约 8.626 ns 而新版约 3.035 ns 的反向状态。因此 A/A≈1 并不能排除两个 A 同时变慢。本批不声称确定了微架构原因，也不把尾部展开称为这种状态的保证修复。

## 归档与复算

[候选源码、80 个正式进程、初筛、完整身份及功能验证](archives.md) (`wrapping_tails/experiments.tar.gz`)。解包后：

```sh
sha256sum --quiet -c SHA256SUMS
python3 -B tails-clang/candidate/bench/wrapping/summarize.py tails-clang/raw | diff - tails-clang/summary.txt
python3 -B pairs-gcc/candidate/bench/wrapping/summarize.py pairs-gcc/raw | diff - pairs-gcc/summary.txt
```

其他两个目录同理。`short-processes.csv` 保留每进程每短长度的中位数，生成器为包内 `analyze.py`。重跑须将相应 `candidate/` 覆盖到基线的独立工作树，并调用其中 `tools/benchmark_wrapping.py --baseline-ref b9dcc96 --processes 5`；具体 Highway/CPU/输出参数见已有基准 README。不要将未采纳候选覆盖正在使用的工作树。
