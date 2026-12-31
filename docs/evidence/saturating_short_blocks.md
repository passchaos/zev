# 未采纳：饱和归约的短输入分块

基线实现 `3596075024c443935ac7366c2e4e7b2c7cc4720d`，正式工具来自 `e99d582`。本轮没有改变发布归约实现。24 个正式进程显示短输入有明显收益，但部分向量边界及长输入退化，故拒绝候选，不把局部优势描述为整体胜出。

## 候选及语义

保持 runtime、same-type u8/u16、nativeN>1 的限制，不改变跨类型逐项转换、signed/checked/wrapping/comptime 路径。比较：

- `direct`：不足一个向量时，独立 inline helper 用 u32 普通加法，最后 clamp。
- `entry`：与 direct 相同算法，将短分派移到 SIMD helper 入口；机器码几乎相同，仅做静态分析和功能验证，没有性能采样。
- `four`：短路径四路 u32 标量累加；LLVM 实际生成四个向量 lane，并增加函数保存寄存器开销。
- `chunks`：短路径按 N/2、N/4、…、1 的完整块分解，精确读、先宽化到 u32 再归约。
- `chunks-tail`：复用 chunks 的 bounded partial helper，既处理短输入，也替代长 SIMD 路径的标量尾部。这是正式复验对象。

N 为 native block 的二次幂宽度。二进制分块每步剩余量小于两倍当前块长；若完整块存在就消耗一次，直至块长 1 后没有剩余。没有重叠加载，没有越界或 padding 假设。短输入普通和不超过 `(N-1)*maxInt(T)`，512-bit 上界为 u8 16,065、u16 2,031,585，能放进 u32；长路径合并后的上界仍由原有 `(2*N-1)*maxInt(T)` 断言覆盖。

## 功能验证

`chunks-tail` 的独立正式工作树执行：

| 项目 | 结果 |
|---|---:|
| Debug/baseline、ReleaseSafe/v3、ReleaseFast/v3 sums | 各 **10/10** |
| AArch64、PowerPC64 大端 ReleaseSafe/QEMU sums | 各 **10/10** |
| ReleaseSafe/ReleaseFast v3 保护页（两个模块均显式配置） | 各 **4/4** |
| 独立短长度、全 max、精确 clamp、逐位置与 comptime fixture | **2/2** |

共 60 次测试执行通过，239 个源码文件执行前后 SHA256 一致。comptime fixture 明确包含 u8/u16、跨 native 阈值的饱和及不饱和数组。没有 AVX-512 运行时声明。其他候选的最小验证和源码分别保留，不能用它们替代正式候选门禁。

## 正式复验

沿用[已发布的真实 Highway full-scan 协议](saturating_vectors.md)：Clang/GCC × P4/E24 × primary/reversed × 三进程，十六轮八 slot，三种输入、两种整数，共 24 进程、2,496 个汇总条件。明确 `--baseline-ref 3596075 --candidate-label short-chunks-tail`；编译前冻结源码，所有进程串行。原始完整矩阵、身份、有限正耗时与汇总验证均通过。

以下几何均值概括两布局、三输入及所列长度，不代表所有工作负载的加权结果。旧/新与最快 Highway/新均大于一有利于候选：

| 编译器/核心 | u8 4–31 项旧/新 | u8 相对最快 Highway | u16 4–15 项旧/新 | u16 相对最快 Highway |
|---|---:|---:|---:|---:|
| Clang/P4 | 1.767× | 1.060× | 1.654× | 1.036× |
| Clang/E24 | 1.959× | 1.257× | 1.516× | 1.106× |
| GCC/P4 | 1.855× | 1.344× | 1.604× | 1.193× |
| GCC/E24 | 1.654× | 1.466× | 1.535× | 1.219× |

这些局部收益没有抵消其他条件的回退：

- u8 32–33 项旧/新几何均值为 **0.710–0.907×**；GCC/P 的中等长度也出现回退。
- GCC/reversed/P/u8/fullrandom/64 约 **0.532×**，增加 **2.315 ns**；同布局 E 核该条件约 **0.582×**，增加 **3.177 ns**。
- Clang/reversed/P/u16/fullrandom/16 约 **0.615×**，增加 **1.205 ns**。
- GCC/E/u8 65,535–65,537 项旧/新几何均值 **0.951×**（范围 0.935–0.969×）；Clang/E 相同组约 0.990×，范围 0.925–1.055×。不能仅凭源码长循环没改就说长性能不变。
- A/A 范围 Clang 0.952–1.061、GCC 0.922–1.031。逐进程全部中位数保留，不过滤慢进程，不从 A/A 接近一推断不存在状态效应。

因此本轮不采纳，也不宣称已解决已发布实现的短输入回退。初筛 direct/chunks/four/chunks-tail 共 16 个 P6/E18 进程，保留全部结果但不混入正式矩阵。entry 没有性能数据。后续应研究短路径与长内核的隔离，避免短优化改变中长路径的代码生成；这只是方向，不是保证修复。

后续[tree 短路径隔离实验](saturating_tree_short.md)获得更稳定的目标短输入收益，但在非目标长度复现严重慢状态，仍未采纳；其中发现的短 lane/comptime 测试缺口已独立修复并发布。

## 归档及复算

[全部候选、初筛、24 个正式进程及定向验证](archives.md) (`saturating_short_blocks/experiments.tar.gz`)。解包后：

```sh
sha256sum --quiet -c SHA256SUMS
python3 -B clang/candidate/bench/saturating/summarize.py clang/raw | diff - clang/summary.txt
python3 -B gcc/candidate/bench/saturating/summarize.py gcc/raw | diff - gcc/summary.txt
python3 -B exploration/formal_analysis.py ./ | diff - exploration/formal-analysis.txt
```

`formal_analysis.py` 的参数是包含 `clang`/`gcc` 目录名之前的路径前缀；`./` 即证据根目录。它同时复算两个目录中的 `process-medians.csv`。范围不是置信区间；full-scan 对手不包含合法的数据相关提前退出算法。
