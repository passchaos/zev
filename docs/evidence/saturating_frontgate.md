# 饱和 tree：前置长度分派与精确短块归约

本轮采用 `frontgate`：对 runtime、同型 u8/u16 的饱和 `sumTreeAs`，先区分 native 长输入与不足一个向量的短输入。相对实现基线 `3596075`，两轮独立完整矩阵显示目标短输入及多数 native 边界有稳定收益。**这不是所有长度均改善的优化**：明确接受 tiny 输入和部分其他条件的退化，不宣称全面超越 Highway 或业界最佳。

## 实现与语义

`src/reduce.zig` 在 wrapping 分派之后、原 tiny 判断之前加入一个窄化分派，限定 runtime、`.saturating`、`T == Acc`、T 为 u8/u16、nativeN > 4：

- `len >= N`：仍通过原来的 never-inline ordered 边界进入长内核。
- `3 < len < N`：内联 `src/reduce/saturating.zig` 的 `short` helper。
- 0–3 项继续执行原 tiny 逻辑；这不意味着机器码或开销不变。

短 helper 按 N/2、N/4、…、1 消耗完整块。每个块都先宽化为 u32，再水平归约，最后统一 clamp。N 是 Block 保证的二次幂；每步剩余长度小于两倍当前块长，完成后小于当前块长，因此精确覆盖输入，无重复读取、越界或 padding 要求。u8 最坏短和 16,065、u16 2,031,585，均小于 u32 上界。最大输入块宽度 512 bit，但宽化临时向量可能达到 1024 bit。

ordered API、长 `saturating.sum`、跨类型逐项 `@intCast`、signed 饱和树、checked、wrapping、comptime 保持原语义。helper 与前轮已验证的 tree-short 相同；本轮改变分派位置。独立 ordered 对象旧/新函数合并到同一地址；长 specialization 机器码保持不变。长 tree 入口由前轮四次判断减为一次，tiny 则多经过前置判断。性能结论仍来自运行，而非这些静态事实。

## 验证

最终独立工作树 HEAD `e1de1ea` 加两个实现文件，实际测试 **99/99**：

| 项目 | 结果 |
|---|---:|
| ReleaseSafe/v3 core | **75/75** |
| Debug/baseline、ReleaseFast/v3 unsigned saturation | 各 **4/4** |
| ARM、大端 PPC64 ReleaseSafe/QEMU 定向测试 | 各 **4/4** |
| ReleaseSafe/ReleaseFast v3 保护页 | 各 **4/4** |
| AVX-512 配置、WASI SIMD128 | 编译通过，**未运行** |

保护页两个模块均显式设置优化/目标并链接 libc，包含不可读地址上的空切片和精确页边界的单项。新增逐 short lane、全部短长度、对齐余数、饱和阈值与 comptime 两侧测试已在 `7bb198b` 发布。本轮源码前后哈希一致；应用到仓库的两个实现及测试文件，与已验证、已计时快照逐字节一致：

```text
src/reduce.zig             69056d45afbaa727310dde77e7dadbc69357bfe96190a6b80594fa54c11d224f
src/reduce/saturating.zig  5586e7f20bab0d021020b46dd027b2c05b428333af512967955da1628bd784fe
src/reduce_tests.zig      b2ca1b803518d9371884dcfea3aaa9194064630901f2fc09bcbbdfd369073ff9
```

前轮 helper 的丢块、越界读及漏 lane 变异证据见 [tree-short](saturating_tree_short.md)，本轮未重复这些相同 helper 的变异，不将其写成本轮新执行。新分派的空/单项安全由本轮保护页实际验证。

## 选择与主机约束

初筛保留 `frontgate` 和 `tiny-first` 各八进程。后者把 0/1 合并判断提前，虽改善部分 tiny 条件，但 2/3 项仍有约 0.73 ns 开销且削弱部分短/native 收益，因此没有选它。

第一轮完整矩阵是 Clang/GCC × primary/reversed × P4/E24 × 三进程、十六轮，共 **24 进程**。复核启动快照发现新出现的无关编译，所以没有仅凭这一轮发布：保留全部结果，追加独立的 **24 进程**完整矩阵。

追加轮每个计时进程前，用只记录 PID/父 PID/状态/CPU/进程名的门禁检查编译/QEMU 任务，发现任务后通过 Linux pidfd 退出事件等待，而非轮询或终止任务。**24/24** 最终启动快照均无匹配任务，共发生 **3 次**事件等待。此门禁不是主机独占，也不能证明进程运行期间始终没有无关负载。诊断不采集完整命令行或环境；早期验证生成的副本快照已移除参数。

两轮冻结源码相同；对象与 ELF 的 `.text` 相同，完整 bridge/ELF 文件哈希不同，不能称完整二进制逐字节相同。每轮都独立保留并核验其实际对象/ELF 哈希，没有修改测量输入或合并掉负面进程。

## 追加完整矩阵的结果

协议仍是同 ELF、同 ISA、真实 Highway 五种 full-scan 实现、共享 noinline 间接计时循环、A/A 与 checksum。每轮先取 `min(old,A/A)/new`、五个 Highway 最小耗时/new，再按进程内、进程间取中位数。表中是条件比值的几何平均；不是置信区间或用户工作负载加权结果。

| 编译器/核心 | u8 4–31 项旧/新 | u8 最快 Highway/新 | u16 4–15 项旧/新 | u16 最快 Highway/新 |
|---|---:|---:|---:|---:|
| Clang/P4 | 2.292× | 1.391× | 2.278× | 1.422× |
| Clang/E24 | 2.187× | 1.747× | 2.029× | 1.490× |
| GCC/P4 | 2.570× | 1.649× | 1.939× | 1.367× |
| GCC/E24 | 2.779× | 1.924× | 2.008× | 1.577× |

追加轮的 **960 个目标短条件全部快于旧版**，最小旧/新约 **1.093×**。u8 32–33 项各组几何均值 **1.090–1.223×**，u16 16–33 项 **1.044–1.129×**。前一完整矩阵对应短组为 u8 2.189–2.783×、u16 1.931–2.246×，趋势一致。

必须同时保留的负结果：

- 0–3 项组几何比值约 **0.687–0.841×**，最差单条件约 **0.571×**。Clang tiny 最大增加 **1.049 ns**；大量空/极短切片的用户不能由短组收益推断自己的工作负载更快。
- 257 项以内，GCC 最大增加约 **1.692 ns**（reversed/E24/u8/sparse1/127）。若把每个长度都要求不退化，本轮不满足。
- 中等长度各组平均虽改善，个别 native/medium 条件仍慢。Clang 的多数中长条件也仍落后本轮最佳 Highway 对手。
- 1,023–8,193 项组几何比值约 **0.998–1.008×**；最长组约 **0.991–1.012×**。Clang/E24/u8 最长条件范围 **0.953–1.077×**，GCC/E24/u8 约 **0.981–1.001×**。不能声称长路径源码不变就完全无退化。
- A/A 范围 Clang **0.945–1.065**、GCC **0.939–1.040**。不删除慢进程，不用 A/A 接近一推断不存在状态效应。

相比[拒绝的 tree-short](saturating_tree_short.md)，本轮没有观察到其 u16/18 的 0.44× 慢状态：第一轮 72 个逐进程输入组为 **0.954–1.330×**，追加轮 72 组为 **1.001–1.444×**。这些组完整保存在两轮各自的 `length18-process-check.json`，不只是看跨进程中位数。这不是证明所有未知布局都不会出现慢状态。

**采用理由：** 两个完整矩阵显示大幅且一致的目标短收益，native 边界各组也改善；代价是上述 tiny 和有限其他条件开销。接受这一明确取舍，继续优化 tiny 分派，而不是宣称全面胜出。所有对手仍限定 full-scan，不包含合法的数据相关提前退出算法。

后续 [tiny 分派两轮四候选初筛](saturating_tiny_dispatch.md)未获得足够稳定的取舍，均已拒绝；不改变本轮发布的实现。[有界中段普通宽化累加](saturating_medium.md)也因目标中段整组退化而拒绝。

## 证据与复现

[归档](archives.md) (`saturating_frontgate/experiments.tar.gz`)保留 16 个初筛、48 个完整矩阵进程、最终验证、源码/对象、主机门禁、正负分析。第一轮位于 `clang/`、`gcc/`，追加轮位于 `repeat/clang/`、`repeat/gcc/`，两轮不混合汇总。

```sh
sha256sum --quiet -c SHA256SUMS
python3 -B clang/candidate/bench/saturating/summarize.py clang/raw | diff - clang/summary.txt
python3 -B gcc/candidate/bench/saturating/summarize.py gcc/raw | diff - gcc/summary.txt
python3 -B repeat/clang/candidate/bench/saturating/summarize.py repeat/clang/raw | diff - repeat/clang/summary.txt
python3 -B repeat/gcc/candidate/bench/saturating/summarize.py repeat/gcc/raw | diff - repeat/gcc/summary.txt
python3 -B analyze.py ./ | diff - analysis.txt
python3 -B analyze.py ./repeat/ | diff - repeat/analysis.txt
python3 -B decision.py . | diff - decision.txt
python3 -B decision.py repeat | diff - repeat/decision.txt
```

原始正式命令与冻结协议由各自 `commands.json` / `metadata.json` 记录；`run_repeat.py`、`repeat-launch.json` 与 `quiet-taskset/taskset` 记录追加门禁，不把裸基准工具描述为提供全机隔离。完整源码归档不重复嵌套历史文档，省略说明见 `exploration/OMITTED.json`。
