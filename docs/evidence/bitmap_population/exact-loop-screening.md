# 精确输出循环简化：静态有效，收益未证实

**本轮不准入生产。** 删除冗余源长度检查确实减少机器指令，但唯一一次初筛没有证明稳定净收益。生产算法不改，不按观测结果选择长度阈值，也不择优重跑。

## 候选与安全边界

候选仅将 `compressForward` 的循环条件从 `src.len - input >= 32 and dst.len - output >= 32` 改成 `dst.len - output >= 32`，并补不变量注释。该私有函数接收的 `dst.len` 是整个窗口的**精确命中数**，不是调用方容量；已消费行中每个命中恰好输出一次，故：

```text
剩余输出数 = 未消费行中的命中数 <= 剩余输入数
```

头部、全零段、全一段和混合组均保持不变量。剩余输出不少于 32 即能保证剩余输入不少于 32。此证明**不能推广到容量为 n 的单遍 streaming helper**。公开范围、容量、重叠检查以及 population、pack、尾部均不变。

- 初始候选 SHA256：`b2c2ce4c173d38551add8e379066bf5ddd9f78ab814d3816dbef2049fb1a5aea`，首次编译前冻结，此后未修改。
- 正确性准备提交：`d69dba0380c83792e68796b1356e175a501b59c7`；性能 old 固定 `fb17aa02e3e9499851e031b8f94efedec3fc63f9`，两者生产代码相同，测试有增补。
- old/new 完整库快照仅 `src/bitmap_compress.zig` 不同。两边均使用已发布的 scalar Window，没有混入工作树未提交的 Window/reduce 或其他候选。

## 正确性与实际机器码

Zig 0.16.0 / LLVM 的 `x86_64_v3-fma-bmi-bmi2` 与 baseline，分别以 ReleaseSafe/ReleaseFast 验证。四配置每组公共核心 **14/14**、memory **5/5**；独立边界 fixture 每组 **6,912 次调用**，只读后缀 fixture 每组 **4,992 次调用**。这些是定向验证，不是全库测试。

实际 benchmark 对象与两个 ELF 的独立复审确认：入口及两条回边的三处源量检查消失，LLVM 另复制一处输出检查，最终净少 **8 条指令、2 条条件跳转、32 B**。`compress_u32` 符号 **2255→2223 B**，没有新增调用、热循环 spill/reload、栈空间或查表体积。静态精简成立，不等于运行更快。

六份实际 population（两对象、四 ELF 符号）都是 **512 B**，机器字节完全相同。它们的布局敏感性是本轮解释限制之一，不能用于后验修正压缩成绩。

## 唯一一次固定初筛

复用已构建并各通过 **1,080 行 check-only** 的两个 ELF。18 长度、五种位图模式、两个偏移；CPU4/P 和 CPU24/E、每核每布局一个进程、12 平衡轮、work=8388608。四进程全部退出 0，**零重试、零失败测量**。

性能范围仅 **u32、独立 src/dst、目标容量 n**；没有原地、u64、精确容量或 Highway 性能对照。每 cell 是逐轮 `min(old,aa)/new` 的中位数，>1 有利于候选。保留 **51,840 原始行、1,440 cells**；whole API 和 population 各 720 cells。

| CPU / 布局 | whole API 等权几何均值 | whole `<1` | population 等权几何均值 | population `<1` |
|---|---:|---:|---:|---:|
| P4 old_new | 0.973670 | 118/180 | 0.957691 | 105/180 |
| P4 new_old | 1.005593 | 83/180 | 1.009968 | 107/180 |
| E24 new_old | 1.016919 | 63/180 | 1.035263 | 108/180 |
| E24 old_new | 0.992103 | 114/180 | 0.959547 | 158/180 |

完整负项为 **378 个 whole API、478 个 population**，不是统计显著回退的计数。不能隐去的条件包括：

- P old_new，63/null/offset7：**0.782396×**，候选耗时相对配对参照增加约 **27.81%**。
- P old_new，64/full/offset7：**0.850833×**，增加约 **17.53%**。
- E 两布局，1023/full/offset0：**0.892434× / 0.898547×**。
- E old_new，1,048,579/null/offset7：**0.903432×**。

full/null 不执行本次修改的组循环，不能把上述差异直接归因于删条件的算法成本。未改 population 的 E 核 33/random/offset0 在两布局为 **0.750901× / 1.299634×**，A/A 却接近 1。A/A 实际调用 old **同一地址**，不是独立布局对照；不以 A/A 接近 1 排除布局影响，也不据 population 比值归一化成绩。

正证据也保留：P 核 511/random/offset7 两布局为 **1.035277× / 1.034860×**；中段混合有约 3–5% 的局部收益线索。归档包含完整 **240-cell 中段混合正负子矩阵**，不是仅列正项，更不作为后验 length gate 的依据。单主机、每核/布局单进程初筛，没有置信区间；等权几何均值不代表生产工作负载权重。

## 可复核归档

[exact-loop-screening.tar.gz](exact-loop-screening.tar.gz)，解包顶层 `zev-bitmap-exact-loop-20261224-01/`，入口为 `README.md`、`RESULT.md`、`RECOMMENDATION.zh-CN.md`。

- SHA256：`52a8653b71585f81b1ecc6957abe4b46914642d96c8008443e01509ba94e71c9`
- **2,297,427 B**，573 个普通文件；`SHA256SUMS` 的 572 条精确覆盖其余文件。
- 560 个原实验文件原样纳入；缓存和无关文件共 1454 个逐项列于 `archive-metadata/EXCLUDED_FILES.csv`，没有裁剪负项。
- 保留候选/基线源码、正确性 fixtures/logs、实际 objects/ELFs、机器码复审、18 长度私有工具、全部 raw/summary、完整负项和授权记录。
- 子代理与父侧分别新解包复验；全部 inventory/历史阶段/source/object/ELF SHA 通过，普通和 `-O` 的冻结 summary/report **逐字节一致**，父侧另核对全部 856 个负项与 summary 的键和值完全对应。

只需 Python 3.11+ 标准库，可在解包后执行（实测 3.12.3）：

```sh
python3 -B /path/to/zev-bitmap-exact-loop-20261224-01/archive_tools/verify_portable.py \
  --output /path/to/new-output-directory
```

输出目录须在解包包体之外且尚不存在；工具分别以普通和 `-O` 子进程离线重算 summary/report，不编译、不运行 ELF 或 benchmark，不修改包体。旧绝对路径仅作来源记录，不需要原实验目录。

历史 source-freeze/no-timing 字段保持当时状态；后来唯一授权 screen 的 `run.json` 才记录本次测量。先前 endpoint RPM 限流不是算法/编译/测试失败：原冻结说明不改，父后来取得的原文和 request ID 单列 `archive-metadata/TOOL_EVENT_ADDITIONAL.md`，事件时间未知不补造。旧工具的 `zero-prefix` 标题不标识本候选，以冻结 SHA、diff 和矩阵为准。

**本轮只发布证据，不发布候选，也不作总体加速或行业领先声明。**
