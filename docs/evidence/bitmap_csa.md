# 长位图 CSA 计数：首轮探索与拒绝采用

**决定：不把此冻结候选合入生产实现。** AVX2 carry-save / Harley–Seal 在 P 核长输入中有效，但短路径出现额外调用，E 核部分长输入也退化。正确性、实际指令检查与性能准入是不同结论；本轮不支持默认采用，更不是 Highway 领先证据。

此方向独立于已拒绝的 [零前缀扫描](bitmap_zero_prefix.md)：CSA 不判断数据是否为零，而是每批精确消费 16 个 32-byte 向量，维护 ones/twos/fours/eights 位平面，将 sixteens 的位数乘 16 累加，再收尾。它保持原有首尾掩码、逐 word 标量路径、comptime 语义和公开 API。

## 冻结实现与归档

- 基线 `fb17aa02e3e9499851e031b8f94efedec3fc63f9`，库差异只有 `src/bitmap_window.zig`。候选 SHA-256：`3e20d282b72f4715db1ac61b42609a4dae7a6cdcf432eca1c480ffd5bdc79e08`。
- 仅 runtime x86-64 LLVM AVX2、interior 至少 **512 bytes** 时进入私有 noinline CSA helper；512 是 16 vectors 的自然安全下限，不是经过校准的性能门槛。保留普通 `pub fn population`，没有更改公共 ABI。
- [完整归档](bitmap_population/csa-screening.tar.gz)，SHA-256：`116352fa9d03d1e79678ad96a62b4383415111cdd9d000ba1f77332464400623`。包含候选、独立 fixture、原始测试可执行文件、对象、两个 ELF、命令及日志、全部 CSV 和负条件；只排除构建缓存。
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
