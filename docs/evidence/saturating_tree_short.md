# 未采纳：饱和 tree 短路径隔离

本轮归约实现仍保留 `3596075`，只发布测试增强 `7bb198b`。tree-only 分块在全部正式目标短长度条件上快于基线，但非目标长度出现可重复的慢状态，因此没有合入性能候选。

## 范围与候选

接续[短分块实验](saturating_short_blocks.md)。初筛 `short-isolated`、`long-isolated` 分别隔离短/长 helper，并同时测量独立 tree 与 ordered 入口；两者 ordered 的调用开销仍造成回退，未采用。后续 `tree-short` 完全恢复发布版 ordered 源码，仅对 runtime、同型 u8/u16、饱和 tree 的 `3 < len < nativeN` 内联精确二进制分块。

每块先宽化到 u32 再求和，最终 clamp。块长 N/2、N/4、…、1，每项只读一次，无重叠或 padding 要求。N 来自 Block 的向下二次幂宽度，输入向量不超过 512 bit。最坏短和 u8 为 16,065、u16 为 2,031,585，均能放入 u32。u8 宽化临时向量可能达到 **1024 bit**，输入向量上限不等于所有中间向量的上限。

comptime、跨类型逐项转换、signed 饱和树、checked 和 wrapping 不进入新 helper。独立 ordered bridge 中旧/新 u8 和 u16 分别合并到同一函数地址；有效 `.text` 1744 bytes、SHA256 `f469abfd8606fbffcc1e62628ac2ba3352e4d2b9534bc435618f58984193bc17`。这仅证明该构建上下文的代码身份，不保证所有调用上下文性能不变。

## 验证及测试改进

第一次最终候选验证使用当时的测试文件：ReleaseSafe/v3 core **74/74**；Debug/baseline、Fast/v3、ARM、PPC64LE、PPC64 大端 sums 各 **11/11**；Safe/Fast v3 保护页各 **4/4**。所有配置均显式指定模块优化/目标，保护页链接 libc。

独立审查发现，原逐 lane 扫描仅测长度 130，不能覆盖 short helper；原新增 comptime 用例也只在 native 阈值以上。随后补充并发布：

- 所有短长度、最大短块的所有元素对齐余数，逐 lane 放入唯一非零 `max-1`。
- 全 1 非饱和输入，以及跨首尾的 `max-1 / max / max+1`。
- u8/u16 comptime 长度 0、1、2、3、4、N−1、N、N+1、2N+1，两 API 均与独立 oracle 比较。

增强后的目标 filter：Debug/baseline、Safe/v3、Fast/v3、ARM、PPC64 大端各 **4/4**；AVX-512 配置及 WASI SIMD128 **仅编译通过**，未运行。正式快照的 95 个 Zig 文件与该增强验证副本完全一致。没有把早先 core 74 的计数当作增强测试文件的全 core 运行结果。发布版实现配合新增测试也单独 Safe/v3 **4/4** 通过。

实际错误变异均先成功编译再执行：漏掉两项块退出 1；额外 volatile 尾读触发 SIGSEGV（−11）。进一步特意在 len=7 丢掉索引 2：旧 lane 测试通过，新 short-lane 测试退出 1，报告期望 254、实际 0。这证明补测填补了盲点，不表示原实现有这些错误。

## 正式性能：24 进程，全部保留

基线 `3596075024c443935ac7366c2e4e7b2c7cc4720d`，候选 HEAD `7bb198b` 加两个实现文件，标签 `tree-short`。沿用真实 Highway、同 ELF/ISA、共享间接计时循环及 checksum 协议：Clang/GCC × P4/E24 × primary/reversed × 三进程，每个进程十六轮，两类型、三输入，共 **2,496 个汇总条件**。按轮取 `min(old,A/A)/new` 及五个 Highway 最小耗时/new，再按进程内/间取中位数；均值为条件比值的几何平均，不是置信区间或工作负载加权收益。

| 编译器/核心 | u8 4–31 项旧/新 | u8 最快 Highway/新 | u16 4–15 项旧/新 | u16 最快 Highway/新 |
|---|---:|---:|---:|---:|
| Clang/P4 | 2.489× | 1.492× | 2.103× | 1.319× |
| Clang/E24 | 2.659× | 1.704× | 1.820× | 1.396× |
| GCC/P4 | 2.222× | 1.585× | 2.172× | 1.445× |
| GCC/E24 | 2.053× | 1.826× | 1.906× | 1.426× |

全部目标短条件旧/新大于一，但并非所有输入长度改善：

- Clang/reversed/E24/u16/18：三种输入约 **0.440×**，增加 **6.28–6.52 ns**，是决定性负结果。
- Clang/P4/u16 63–257 项几何均值 **0.915×**；GCC/P4/u8 32–33 项 **0.860×**，个别条件低至 **0.690×**。
- GCC 的 257 项以内最大中位 ns 增加约 **1.216 ns**；tiny 输入也有回退，不能说原算法未改所以 tiny 性能不变。
- 1,023–8,193 项各组几何比值约 **0.988–1.003×**；最长组三项约 **0.998–1.064×**，没有把长输入收益视为保证。
- A/A 范围 Clang **0.956–1.088**、GCC **0.961–1.060**。接近一不能排除共享慢状态，也不能确定微架构原因。

## 同 ELF 追加确认：6 进程

没有删除或替换正式进程。复用 Clang 的原始两个 ELF，在 E24 各追加三进程、完整十六轮矩阵：reversed 的 p1 再次出现 u16/18 三输入 **0.440×**，旧版约 **5.38 ns**、新版约 **12.23 ns**；其余两个 reversed 进程约 **1.047×**。primary 大多数约 1.047×，一个进程的 zero 约 0.916×。

因此慢状态不是每次出现，但确实可重复。没有硬件计数器证据将其归因为分支预测、缓存、频率或系统调度。不能仅凭长向量循环相同就忽略它，也不能用追加样本的较好中位数冲掉原正式负结果。本轮拒绝；下一步研究前置长度分派，仍须重新验证。

后续[前置长度分派](saturating_frontgate.md)经两轮完整矩阵采用：保留短输入收益，未再观察到本轮 u16/18 慢状态，但明确接受 tiny 与部分其他条件回退。

## 诊断快照脱敏修正

最初发布的归档误收录了进程命令行中的服务令牌。当前归档已将这些凭据参数替换为 `<REDACTED>`，并重新生成根哈希清单；源码、对象、计时 CSV 和结果没有改变。**此修正不撤销凭据，也不清除已有 Git 历史**，受影响服务仍需轮换令牌。后续主机观察仅应记录 PID、父 PID、进程名与资源信息，不采集完整参数。脱敏范围见归档 `REDACTION.md`。

## 主机与证据限制

本会话全部验证结束，并通过内核进程退出事件等待已知其他构建结束后，才启动正式计时。启动前快照未发现其他编译/QEMU；也保存结束快照。**主机未独占，两个快照不是持续监控**，不能保证期间没有无关负载。比较仍限定 full-scan，不包含数据相关提前退出算法，不能宣称整体超越业界最佳。

[实验归档](archives.md) (`saturating_tree_short/experiments.tar.gz`)包括 20 个初筛、24 个正式及 6 个追加进程；拒绝的隔离候选源码、最终源码、对象、哈希、日志、静态审查、变异和测试均保留。解包后复算：

```sh
sha256sum --quiet -c SHA256SUMS
python3 -B clang/candidate/bench/saturating/summarize.py clang/raw | diff - clang/summary.txt
python3 -B gcc/candidate/bench/saturating/summarize.py gcc/raw | diff - gcc/summary.txt
python3 -B analyze.py ./ | diff - analysis.txt
python3 -B confirm.py . | diff - confirmation/analysis.txt
```

`analyze.py` 同时复算逐进程中位数 CSV；`confirm.py` 检查追加 ELF 身份、完整进程/单元矩阵、原始哈希及有效耗时，再输出诊断结果。探索副本中重复的历史文档归档不再嵌套打包，省略项及原哈希见 `exploration/OMITTED-HISTORY.json`；本轮源码、对象、测试和原始测量不受影响。
