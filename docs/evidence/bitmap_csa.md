# 长位图 CSA 计数：首轮探索与拒绝采用

**决定：不把此冻结候选合入生产实现。** AVX2 carry-save / Harley–Seal 在 P 核长输入中有效，但短路径出现额外调用，E 核部分长输入也退化。正确性、实际指令检查与性能准入是不同结论；本轮不支持默认采用，更不是 Highway 领先证据。

此方向独立于已拒绝的 [零前缀扫描](bitmap_zero_prefix.md)：CSA 不判断数据是否为零，而是每批精确消费 16 个 32-byte 向量，维护 ones/twos/fours/eights 位平面，将 sixteens 的位数乘 16 累加，再收尾。它保持原有首尾掩码、逐 word 标量路径、comptime 语义和公开 API。

## 冻结实现与归档

- 基线 `fb17aa02e3e9499851e031b8f94efedec3fc63f9`，库差异只有 `src/bitmap_window.zig`。候选 SHA-256：`3e20d282b72f4715db1ac61b42609a4dae7a6cdcf432eca1c480ffd5bdc79e08`。
- 仅 runtime x86-64 LLVM AVX2、interior 至少 **512 bytes** 时进入私有 noinline CSA helper；512 是 16 vectors 的自然安全下限，不是经过校准的性能门槛。保留普通 `pub fn population`，没有更改公共 ABI。
- [完整归档](archives.md) (`bitmap_population/csa-screening.tar.gz`)，SHA-256：`116352fa9d03d1e79678ad96a62b4383415111cdd9d000ba1f77332464400623`。包含候选、独立 fixture、原始测试可执行文件、对象、两个 ELF、命令及日志、全部 CSV 和负条件；只排除构建缓存。
- 原始工具直接使用已发布的 `bench/bitmap_population/`，其历史报告标题中的 “zero-prefix” 没有重写。**候选身份以源码 SHA 为准，不能以旧标题识别算法。**
- 全新解包 **485/485 文件 SHA 检查通过**。源码、对象、ELF、构建/计时日志和 fixture 清单已核对；普通 Python 与 `-O` 的 summary/report 均逐字节复算一致。全部 **783 个负单元**与完整 summary 精确对应，无遗漏。解包输入复核不变，没有重新计时。

## 正确性与精确读取

| 验证 | 配置 | 实际执行结果 |
|---|---|---|
| 原有 Window 测试 | AVX2 LLVM Safe / Fast | 各 6/6 |
| 独立逐位 oracle、进位、余数、掩码、稀疏位 | AVX2 / baseline × Safe / Fast | 各 8/8；每配置 57,816 runtime + 192 comptime 窗口 |
| 直接 bitmap 保护页 | AVX2 Safe / Fast、baseline Safe | 各 1/1；每配置 4,608 窗口 |
| 公开 BitmapInto 保护页 | AVX2 Safe / Fast | 各 2/2 |
| 两个 benchmark ELF check-only | old_new / new_old | 各 780 行；另 66 项 CLI 检查 |

合计 **51 次 Zig test 执行通过**（17 个具名测试跨配置执行），无跳过或算法断言失败。独立 carry fixture 包含两个 batch 的全部 0..16 计数配对、持续跨零批的 carry、每一个 singleton、全部 byte remainder 和固定随机数据。直接保护页把**位图**放在左右不可访问页边界，覆盖 interior **511/512/513、1023/1024/1025 bytes**、全部 bit offset/tail 组合，不把逻辑源长度误当位图字节数。每个 AVX2 guard 配置的 4,608 次检查中 **768 次走标量、3,840 次走 CSA**；保护页本身没有穷尽所有 alignment×suffix 组合，这部分由普通 oracle fixture 和静态 load 审阅覆盖。

归档中的公开 compress guard 最大 interior 只有 **34 bytes**，未进入 CSA；expand 使用独立的 `matchesPopulation`，不调用本候选的 `Window.population`。因此公开 guard 只提供既有 API 回归检查，**不是长 CSA 路径的公共 API 综合保护页证据**；基准的 padding/sentinel 同样不能证明精确读取。baseline LLVM 对象、nonLLVM AVX2-target 对象与 AArch64 Safe 测试产物编译通过，其中 nonLLVM/AArch64 在本批**仅编译**，不是目标执行证据。具体命令、测试计数和边界见包内 `artifacts/fixture-report.md`。独立只读复审确认 CSA 恒等式、跨批次进位、残余权重及实际 load 范围成立，未发现阻塞保存拒绝结果的缺陷。

首个 fixture 格式检查曾非零退出，随后只修复空白；原始命令和日志保留。父侧只读复核脚本也曾将 summary 分组键误写为 process_id，改为实际 schema 后通过；这不是计时失败或重跑。可移植只读入口为包内 `review/verify.py`，原始写报告脚本不应在冻结包上直接重跑。

## 实际对象：有收益的循环，也有短路径损失

`check-only/objects/new.o` 的 CSA 主循环 `[0x950,0xb5b)` 为 **523 bytes / 103 指令**，每轮 16 个精确 32-byte load。LLVM 实际生成 nibble **VPSHUFB + VPSADBW**，主循环内没有栈访问、spill 或调用。尾部的寄存器保存不计为循环 spill。

但 LLVM 将候选 `Window.population` 变为独立 582-byte 函数，而基线在两个 bridge 中自动内联；候选两个 bridge 都增加了一次调用。**标量源码没改，不代表短输入机器码或成本不变。** 此观察支持额外调用开销的解释，但没有证明每一个测量差异的原因。对象 `.text` 从 **2767 → 3383 B（+616 B）**，CSA helper 为 1063 B，新增常量 84 B。本批不是整 ELF 的 ISA 认证。

## 唯一一次初筛：保留全部回退

沿用固定 13 个长度、5 种 pattern、offset 0/7、两个链接布局；CPU4/P 与 CPU24/E 各布局一次进程，每进程 12 个平衡轮，work=8388608。四个进程全部通过，**零重试**；保留 **37,440 行**原始样本、**1040 个**分层汇总。

比值为每轮 `min(old,A/A)/new` 后取中位数，**大于 1 才有利于候选**。下表是固定条件等权几何均值，不是业务加权收益；CSV 仍分别保留布局与 offset。A/A 与 old 同址，不是独立编译布局控制。

| 核 / API | n ≤ 4096 bits | n = 32768 bits | n = 1048579 bits |
|---|---:|---:|---:|
| P / population | 0.8404× | 1.5733× | 1.9707× |
| P / compress_u32 | 0.9413× | 1.1248× | 1.1509× |
| E / population | 0.8401× | **0.9261×** | 1.0371× |
| E / compress_u32 | 0.9203× | 1.0042× | 1.0076× |

- 两核短 population 均 **220/220 条件落后**。完整 compress 短输入 P 为 **167/220**、E 为 **135/220** 落后；最坏条件的新耗时分别 **+48.12% / +74.76%**。
- E 核 32768-bit population **20/20 条件落后**，比值 **0.9151–0.9311×**，不能用 A/A 接近 1 抹去这些负结果。
- P 核长 population 收益没有等比例传递给完整混合压缩：最大长度 full/random/zero-first-word 只有约 **1.00–1.01×**，full 仍有负单元。长全零公开压缩约 **1.87×**，不能代表其他分布。
- E 核两个长长度完整 compress 各 **10/20** 条件落后；最大长度 full/random 几何均值 **0.9932 / 0.9964×**。zero-prefix 与 zero-first-word 也有负单元。
- 全部 **783/1040 个 ratio < 1 条件**随 `analysis/all-negative-cells.csv` 保存；按 CPU/API/长度/pattern 聚合的所有负结果见 `analysis/NEGATIVE_CONDITIONS.md`。

该矩阵在 interior 510/511B 后直接跳到 4094/4095B，**没有计时覆盖 512B 门槛邻域**。只重复同一热输入、每 CPU/布局单进程，不能建立重复性、置信区间、冷数据吞吐或真实负载优势。仍保留基线，不调阈值重跑本轮结果。

## 复验

```sh
mkdir -p /tmp/opencode/bitmap-csa-replay
tar -xzf docs/evidence/bitmap_population/csa-screening.tar.gz \
  -C /tmp/opencode/bitmap-csa-replay
cd /tmp/opencode/bitmap-csa-replay
sha256sum -c SHA256SUMS
python3 -B review/verify.py .
```

需要重新构建时，从仓库根执行（只构建/check-only，不计时）：

```sh
python3 -B bench/bitmap_population/build.py --repo . \
  --candidate /tmp/opencode/bitmap-csa-replay/bitmap_window.zig \
  --output /tmp/opencode/bitmap-csa-rebuilt --cxx g++-13
```

后续将“长输入 helper”与“短路径内联结构”分离，预先固定一个更保守候选及门槛邻域矩阵；后续结果必须独立记录，不能替换本批回退。

## 保守长窗口与门槛邻域：仍不准入

第二份 CSA 候选预先只改两处：`population` 显式 inline、public dispatch 改为 **interior ≥16384 bytes**；helper 和 512-byte 批次逐字节不变。候选 SHA-256 为 `21b691e44e72377203e99979f9726d88767be292d52655a41b35b6277e65b901`。没有在结果出来后继续扫描门槛、改候选或重跑择优。

[第二轮完整归档](archives.md) (`bitmap_population/csa-long-screening.tar.gz`)，SHA-256：`f91623c260b856136c69effbaf89cf16fbf01a60f7b4c6ee9d99f36f040a7579`。全新解包 **1246/1246 SHA 检查通过**；普通/`-O` 的 summary/report 逐字节复算一致。父侧另核对了两处源码差异、源码/对象/ELF/命令/fixture 哈希及全部负单元对应关系，未重新计时。

### 固定矩阵与正确性

保留原 13 个长度，预先增加 `65536,131072,131073,131074,131075,131080,131081,131082,262144,524288,2097155` bits，共 **24 长度**。只有私有工具 `bench.h/build.py/summarize.py` 的三处长度声明变化；ABI、pattern、offset、oracle、轮数及工作量不变。冻结 diff 和 `matrix.json` 随包保存，**仓库公开工具仍为原 13 长度**。

实际 `interior = ceil((offset+n)/8)-2`：

| offset | 前一个标量长度 | 首个 CSA 长度 | 首个 CSA 的 interior |
|---:|---:|---:|---:|
| 0 | 131080 bits | **131081 bits** | 16384 bytes |
| 7 | 131073 bits | **131074 bits** | 16384 bytes |

不能直接把 131072 bits 标为已进入 CSA。结果按真实 dispatch 分组，混合 offset 条件没有全部归到长路径。

- **116 次 Zig test 执行通过、无 skip**；包含 benchmark 精确目标的 Safe/Fast、门槛±1、所有首尾掩码、32-byte 余数和 512 种批次尾长、跨 32/33/64 批进位及 ≥16KiB comptime 回退。公开 API 的旧保护页仍不能代替长路径综合验证；本轮直接位图保护页为多页映射。
- 新 fixture 曾因 `u1` 推断出现 **2 次编译错误**，只修复 fixture 的 `usize` 标注，候选没有改变；失败日志与后续成功产物都保留。
- 私有 validator 普通 Python 与 `-O` 各 **47 项通过**：保留 36 项旧校验，8 项硬编码旧矩阵计数的测试由 11 项扩展矩阵测试替代；完整输入接受，缺 case/缺 row 拒绝，没有放松校验。
- 两 ELF check-only 各 **1440 行通过**，CLI **66 项通过**。AArch64/nonLLVM 补充产物只是 compile-only，不计为运行证据。

### 实际对象与唯一一次初筛

额外的 `Window.population` 调用已经消失，CSA 调用受 16KiB 分支保护；whole API 栈帧大小没有增加。但内部 population 包装额外保存 R15 并分配 24B 栈，所审计的 tiny/null whole 路径显式栈访问 **10→11**。因此不能称短路径“零额外成本”。CSA 主循环与首轮机器码相同、循环无 spill/call，对象 `.text` 增量为 **1160 B**。

CPU4/P、CPU24/E × 两布局，各一次进程、12 轮，work=8388608，**零重试、无失败测量**；保留 **69,120 原始行、1,920 汇总单元**。下表仅列真正进入 CSA 的条件；仍是每条件 `median(min(old,A/A)/new)` 后等权几何均值，不是应用收益或置信区间。

| 核 / API | CSA 条件几何均值 | 单元范围 | 小于 1 的单元 |
|---|---:|---:|---:|
| P / population | 1.9653× | 1.9334–1.9957× | 0/150 |
| P / compress_u32 | 1.1672× | 0.9943–1.9568× | 7/150 |
| E / population | 1.0197× | 0.9849–1.0556× | 5/150 |
| E / compress_u32 | 1.0099× | 0.9539–1.0700× | 39/150 |

P 核公开压缩的全零为 **1.9149×**，full/random 则只有 **1.0118/1.0227×**；E 核 full/zero_prefix 为 **0.9974/0.9949×**。不能把零输入收益推广到完整工作负载。

短 whole API（n≤4096）仍为 P **0.9762×、129/220 单元落后**，E **1.0057×、102/220 单元落后**；最差保留单元 P **0.830687×（耗时+20.38%）**、E **0.878089×（+13.88%）**。全矩阵 **1017/1920 个负单元**均保存，没有 epsilon 过滤；近 1 变化不能全部解释为统计显著回退。归档独立复核直接从 raw 重算 paired/A/A，差值为零，全部负单元与主报告一致。

**仍不准入这份候选。** P 核长 population 是可继续研究的线索，不是跨 P/E 或通用公开压缩的领先证明。没有 Highway 对照、独立进程重复性或真实负载加权验证。下一方向转向有充分容量/别名保证时省去全窗预扫描，而不是继续改变 CSA 门槛选取成绩。

第二轮解包后的只读入口是 `check-only/harness/summarize.py --rounds 12 check-only/screening/raw/*.csv` 与 `check-only/harness/report.py check-only/screening/summary.csv`。早期 freeze/no-timing 字段记录的是准备阶段，不覆盖后来的明确授权及唯一测量；私有测试还断言当时 `check-only` 尚不存在，不是可直接在完整归档上重跑的通用命令。复跑边界详见包内 `ARCHIVE.md`。
