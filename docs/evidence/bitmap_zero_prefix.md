# 位图零前缀：拒绝默认采用的初筛

**决定：不合并生产候选，保留当前标量计数。** 本批建立可独立复跑的比较工具，归档正负结果，并补齐保护页和变异验证。长全零输入有明显收益，但中短及混合输入出现回退，不以局部峰值替代整体准入。本批没有真实 Highway 比较，不支持“超越业界最佳”的结论。

独立的长位图 carry-save 方向见 [CSA 首轮探索](bitmap_csa.md)；该候选及其全部回退另行归档，没有覆盖本批数据。

## 冻结实验

[原始归档](archives.md) (`bitmap_population/screening.tar.gz`) 保存源码、对象、两个 ELF、完整计时 CSV、编译命令与摘要；不是从旧对话重造数据。归档 SHA-256：`e9c2644e42643b2c6274f3460efdcbc5449a02afaf6b56364d6e4b2a6e2b740f`。

- 基线为 `fb17aa02e3e9499851e031b8f94efedec3fc63f9`。候选仅替换 `src/bitmap_window.zig`，SHA-256 为 `13ef74515185abc3546c2807418e3165fb8c0749081c316d632fb62f7d10c091`。未纳入工作树中的归约候选。
- 候选在 x86-64 LLVM AVX2 下，以四个 32-byte 向量检查每个 128-byte interior 批次；只跳过全零批，首个非零批和剩余尾部仍按标量 word 计数。首尾掩码、其他目标和 comptime 保留标量语义。候选也将 `population` 改为显式 inline，因此不能把全部差异归因于扫描本身。
- Zig 0.16.0 ReleaseFast、GCC 13，目标 `x86_64_v3-fma-bmi-bmi2`，无 LTO。本机 i9-13900K，CPU4/P 与 CPU24/E，两个真实地址顺序相反的 ELF。CPU/布局各一个进程、12 轮、六种平衡调用顺序，共 **37,440 行**原始样本；无重试、无择优重跑。
- 每个 ELF 的 check-only 均通过 **780 行**：130 输入 × 两个入口 × old/A/A/new。A/A 与 old 同址，仅用于观察采样噪声，不是独立编译或独立布局控制。
- `population` 是有效窗口的内部计数，不含 `Window.checked`；公开 `compressBitmapInto(u32)` 包含全部原有检查，但本计时只使用独立缓冲区和 `n` 元素容量。
- 固定长度为 1、63、511、1023、1031、1032、1033、2056、2057、2073、4096、32768、1048579 bits；位偏移 0/7；位图地址为 64-byte 对齐地址 +1。五种输入为全零、全一、固定随机、前三季度逻辑位为零、首八个 interior 字节为零而后续随机。

同一 noinline 间接循环计时所有槽，实际反汇编保留间接调用和逐次返回值检查。逐位 volatile oracle 独立生成计数和稳定压缩参考。每个 sample 前后检查完整输出、未写容量、两侧哨兵及源/位图不变性；不是每次 iteration 都逐项校验内容。重复热输入、共同调用/校验开销、单进程及单机结果不能外推到冷数据或实际应用分布。仅固定亲和性，没有独占核或全机隔离保证。

## 结果与负证据

每轮先算 `min(old,A/A)/new`，每进程取中位数。下表是各固定条件等权的描述性几何均值，**大于 1 有利于候选**；不是应用加权收益或置信区间。CPU/布局/offset 的每个条件仍分别保留在原始 summary。

| 核 / 入口 | 全零 | 全一 | 随机 | 长零前缀 | 仅首 word 零 |
|---|---:|---:|---:|---:|---:|
| P / population | 1.459× | 0.934× | 0.936× | 1.074× | 0.869× |
| P / compress_u32 | 1.433× | 0.985× | 0.968× | 0.982× | 0.953× |
| E / population | 1.378× | 0.936× | 0.936× | 1.063× | 0.876× |
| E / compress_u32 | 1.377× | 0.992× | 1.015× | 1.006× | 1.011× |

32768/1048579-bit 全零条件：内部计数 P 为 **2.297–3.299×**、E 为 **2.136–2.749×**；公开压缩 P 为 **2.127–3.209×**、E 为 **1.997–2.671×**。这是本候选最有希望的方向，但不抵消下列损失：

| 核 / 入口 | 条件 | 配对比值 | 候选耗时变化 |
|---|---|---:|---:|
| P / population | 长零前缀，1032 bits，offset 7，new_old | 0.7274× | +37.48% |
| P / compress_u32 | 全一，63 bits，offset 0，new_old | 0.7745× | +29.11% |
| E / population | 长零前缀，1033 bits，offset 0，old_new | 0.7721× | +29.52% |
| E / compress_u32 | 全一，1032 bits，offset 0，old_new | 0.8678× | +15.24% |

1040 个分层条件中，468 个配对比值低于 0.97。内部计数的最坏条件在两种布局都有负证据，但单次初筛仍不足以给出重复性或置信保证。A/A 接近 1 不能排除共同慢状态；没有用硬件计数器确定原因，不将布局、频率、分支预测等猜测写成事实。两个 bridge 及可达助手的对象 `.text` 从 2767 B 增为 3479 B（+712 B），`.rodata` 均为 2048 B。

因此**拒绝这份候选的默认替换**，而不是选择全零数据或较快布局后宣布获胜。后续可将“大窗口扫描”和“内联结构变化”分开实验，重新覆盖同一负载及阈值两侧；本轮不扫描阈值择优。

## 正确性、工具和复算

- 当前候选在 strict-v3 ReleaseSafe/ReleaseFast 各通过 **16/16** 位图测试；baseline ReleaseSafe 同样通过 **16/16**。窗口测试还通过显式 LLVM Debug、自托管 Debug、ReleaseSmall，以及 AArch64 / 大端 PowerPC64 的 ReleaseSafe QEMU 执行，各 **6/6**；WASI 仅编译，不计为运行证据。
- 已发布的 [保护页补充](bitmap_validation.md) 不依赖候选，覆盖稀疏批次、ignored 首尾位、精确容量及错误回滚。
- 变异脚本新增 `--candidate` 与 `--avx2`，在临时副本验证漏掉第四向量、首非零批、标量尾部。原有 4 项与新增 3 项共 **7/7** 被实际运行断言拒绝；候选未安装进生产库。
- Summary 的 **44 项**工具测试在普通 Python 与 `-O` 下均通过。全部 **253 个**实验文件的源码/对象/命令/计时哈希已核对；普通和 `-O` 的 summary、Markdown 报告复算逐字节相同，输入文件未变。封包后全新解包的 **254/254** 文件 SHA 校验通过（多一份封包说明）；再次普通/`-O` 精确复算通过，两个解包 ELF 的 check-only 各 **780 行通过**，没有重新计时。
- 只读复审确认 C++/Zig bridge、oracle 和计时循环没有本矩阵的阻塞缺陷。发现 CLI 的 `strtoull` 接受带前导空白的负数：后续工具已改为纯十进制数字验证，**66 项 CLI 检查通过**。原始筛选参数均为正常正整数，旧 ELF/CSV 未被覆盖，也未因修复而重新计时。
- 后续工具支持显式 `--repo` / `--candidate`，从保留基线算法的隔离工作树重建两个 ELF，check-only 再次各 **780 行通过**。构建成功不是新一轮性能结果。
- 保留实际反汇编，但未声称整 ELF 通过 ISA 审计。LLVM 在已知非零输入上可能将 REP-BSF 显示为 TZCNT；共享 libc 的运行时实现选择也不等于这些对象的编译选项。

## 复跑

```sh
# 解包到新目录；不依赖历史 /tmp 文件。
mkdir -p /tmp/opencode/bitmap-screen-replay
tar -xzf docs/evidence/bitmap_population/screening.tar.gz \
  -C /tmp/opencode/bitmap-screen-replay
cd /tmp/opencode/bitmap-screen-replay
sha256sum -c SHA256SUMS
python3 -B harness/summarize.py --rounds 12 screening/raw/*.csv > /tmp/opencode/bitmap-summary.csv
diff -u screening/summary.csv /tmp/opencode/bitmap-summary.csv
python3 -O -B harness/report.py screening/summary.csv > /tmp/opencode/bitmap-report.md
diff -u screening/SCREENING.md /tmp/opencode/bitmap-report.md
```

从仓库根运行更新后的工具（只构建并执行 check-only，不计时）：

```sh
python3 -B bench/bitmap_population/build.py --repo . \
  --candidate /tmp/opencode/bitmap-screen-replay/snapshots/new/src/bitmap_window.zig \
  --output /tmp/opencode/bitmap-screen-rebuilt --cxx g++-13
python3 -B docs/evidence/bitmap_validation/mutation_check.py --repo . \
  --candidate /tmp/opencode/bitmap-screen-replay/snapshots/new/src/bitmap_window.zig \
  --temp-dir /tmp/opencode --avx2
```

原始工具快照与后续 CLI/显式来源支持的差异均保留；不要把后续构建冒充原始计时 ELF。

## 单独撤销强制内联的诊断

进一步只删除上述候选 `Window.population` 声明中的 **7 字节 `inline `**，没有添加 `noinline`，也不假定编译器最终是否内联。128-byte 阈值及算法逐字节保留，未扫描其他变体。新候选 SHA-256 为 `3c445725676658140790b9897bccdcc2c12561a1070748b201c7d275d8dec322`。

[诊断原始归档](archives.md) (`bitmap_population/inlining-diagnostic.tar.gz`) 的 SHA-256 为 `310a2beb579bd6a86ca63c0b91f914ed66e878a0b78f5d687916ef5f90192a4d`。归档包含源码差异、测试日志、两个新 ELF、全部原始样本和报告；与上一实验分开保存。唯一源码差异、全部源码/对象/命令/计时哈希均已重新核对；全新解包 **283/283** 文件 SHA 检查通过，普通 Python 与 `-O` 的 summary/report 逐字节复算一致。

- ReleaseSafe / ReleaseFast 窗口测试各 **6/6**，check-only 各 **780/780**，CLI **66/66**。本诊断没有另跑保护页矩阵，不以基准哨兵代替保护页。
- 沿用固定矩阵、两个布局、CPU4/P 和 CPU24/E，每组一次 12 轮，零重试；新计时共 **37,440 行**、**1040 条**分层汇总。
- 每个数字仍是**本实验同轮** `min(old,A/A)/new` 的中位数，再按 pattern 等权几何平均。不是两个候选之间的同轮配对。

| 核 / 入口 | 全零 | 全一 | 随机 | 长零前缀 | 仅首 word 零 |
|---|---:|---:|---:|---:|---:|
| P / population | 1.3561× | 0.8878× | 0.8858× | 1.0205× | 0.8370× |
| P / compress_u32 | 1.2974× | 0.9720× | 1.0046× | 1.0009× | 0.9827× |
| E / population | 1.2736× | 0.8962× | 0.8966× | 1.0088× | 0.8385× |
| E / compress_u32 | 1.1370× | 0.9413× | 1.0015× | 0.9831× | 0.9825× |

内部 population 的 P 核最差为 **0.6850×（耗时 +45.98%）**。完整压缩 P 核在 63-bit 长零前缀条件为 **0.7027×（+42.32%）**；E 核的 1-bit 全零条件为 **0.5721×（+74.80%）**。部分中等长度混合压缩较同轮 baseline 有收益，但极短输入的损失没有消失。

**此诊断也不采用。** 跨实验看到部分 P 核混合条件改善，不能解释为撤销 inline 的已证实因果收益：工具版本、机器码布局与采样时段均有区别，完整并列表和所有负条件随归档保留。不为改变这些结果而调整阈值或重跑择优。

新归档的只读复跑入口为 `experiment/harness/summarize.py --rounds 12 experiment/screening/raw/*.csv` 与 `experiment/harness/report.py experiment/screening/summary.csv`。原始 `validate.py` / `analyze.py` 是带旧绝对路径、会写派生报告的实验脚本，不是归档的可移植只读复跑入口；详见包内 `ARCHIVE.md`。
