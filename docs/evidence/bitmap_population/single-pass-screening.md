# 单遍 bitmap compression：冻结候选初筛（不准入）

**结论：不准入生产。** 本页仅归档一次已授权的 old/new 初筛及此前正确性/静态产物，不修改生产候选，不以局部正项宣称总体提升、正式统计准入或行业领先。

## 归档与复核

归档：[single-pass-screening.tar.gz](single-pass-screening.tar.gz)。解包顶层为 `single-pass-screening/`；首先阅读 `ARCHIVE.md`。

- 归档 SHA256：`a6b380107adff4a16e1d6d6a58e70da4e14cfa649e072f5f9094c91461e3856b`
- 归档大小：**3,377,230 bytes**；regular files：**715**；根 `SHA256SUMS` 共 **714** 条（不自引用）。
- 原文件按字节保留 **682 files / 19,241,862 bytes**，其中有真实候选/基线、正确性 fixture、全部成功/失败日志、实际 objects/ELFs、IR/反汇编、冻结工具/源 diff、matrix/commands/manifests、全部原始数据及独立分析脚本。
- `archive-audit/EXCLUDED_FILES.json` 逐文件说明 **2041 files / 521,590,433 bytes** 的排除：旧仓库 docs/evidence 归档、无关文档/bench/tools/examples/CI、全部编译缓存。没有借此裁剪实验失败、负项或实际检查产物。
- 在新解包目录执行普通和 `python -O` 的只读 portable replay；全量 SHA、冻结/最终校验、原始矩阵、summary/report 精确重放与负项完整对应均通过。未编译、执行 ELF、重跑正确性或启动计时器；replay 前后文件集合、hash、大小、mode、mtime 不变。

```sh
python3 -B /path/to/single-pass-screening/archive-audit/replay.py
python3 -B -O /path/to/single-pass-screening/archive-audit/replay.py
```

Python **3.11+** 标准库即可（冻结 harness 语法要求；实测 3.12.3），无编译器、Git repo、objdump 或第三方包依赖。replay 禁止文件写入、子进程/网络及 Python timer 调用。保留的历史 build/screen 命令不能作为 replay 命令执行；它们的绝对路径和环境依赖没有被改写。

## 候选身份与目标

真实候选是 `src/bitmap_compress.zig`：

```text
16375a37f3613b2d4ccdbbd534c5ea905c8fa8c88b75849fbf15c786a332cf8f
```

old/new 的 97-file library snapshot 仅此文件不同。两侧实际 `bitmap_window.zig` 均为 scalar baseline，SHA256 为 `8b7cd074c13b5efd3e9ba23b1f9bb9159acdce68a225926337bd321aeadc1ae9`，不是原工作树 dirty Window。

- 正确性来源 commit：`54b598d001bc4fc1101e8824fa7d0df79c838bd7`；benchmark baseline pin：`fb17aa02e3e9499851e031b8f94efedec3fc63f9`。两者生产源一致，仅 Window 测试文件不同；完整快照保留。
- 前期 strict-v3 wrapper 使用 Zig 0.16.0 / LLVM `-mcpu=x86_64_v3`；实际 benchmark 则沿用 `x86_64_v3-fma-bmi-bmi2`，C++ 同步显式减 FMA/BMI/BMI2、strict float、无 LTO。**两种 target/入口不同**：wrapper u32/u64 符号为 2335→4265 B / 2523→6117 B；实际 benchmark u32 为 2255→4139 B（+1884 B），不能混用。
- 发布工具来源 `d69dba0380c83792e68796b1356e175a501b59c7`。原 13 长度工具完整保留，私有工具只改 CANDIDATE 和三处长度声明，加入自然边界 `[31,32,33,64,65]` 后共 18 长度，另加普通/-O 各 6/6 的定向测试；不是阈值调优，也不冒称旧 13 长度 broad tests 已验证私有矩阵。
- 历史 `zero-prefix` / population 标题不标识本候选，以 SHA、matrix、diff 和 `ARTIFACT_NOTE.md` 为准。

## 正确性、失败与历史阶段

前期四配置（strict-v3/baseline × ReleaseSafe/ReleaseFast）分别通过 standalone 21/21、public bitmap core 14/14、public bitmap guard root 4/4、roomy protected-page 3/3，共 16 个成功命令。这是定向 bitmap 验证，不是全库 suite；正确性覆盖不补足未测的性能范围。

两次失败均为 inspection-only wrapper 的 u16 推断问题，分别是 candidate/baseline 的 `object-v3-fast-01`；失败源、原始日志、非零 exit records、widening 修复 diff 和成功 `-02` 全部保留。生产候选没有修正。

source-only、前期 no-timing、PRESCREEN/matrix/manifest 的 `timing_started=false` 是各阶段冻结时的历史状态，不重写为当前状态。后续唯一 screen 确已执行；完成记录在 `single-pass-screen-01/screening/run.json` 与 `SCREEN_FINAL_STATE.json`。归档复核本身没有新增采样。外层 `timing_collected=false` 也不证明历史子工具从未用时钟：原 unittest 日志保留了自身 `Ran ... in ...s`，不把它冒充 benchmark 数据；此次 replay 则阻止 Python timer/clock 调用。

## 一次初筛的完整结果

范围仅 **u32、src/dst disjoint、dst capacity=n**。首次构建/check-only 通过：每布局 1080 rows、每 API 180 cases、66 CLI checks。固定 CPU4/P old_new→new_old，CPU24/E new_old→old_new；每对一个进程、12 rounds、work=8388608，**0 retries / 0 failed measurements**，无结果驱动源码修改或重测。

完整保留 **51,840 raw rows / 1,440 summary cells**。每 cell 为配对 `min(old,aa)/new` 的 12 轮中位数，>1 对 new 有利；whole-API 与 population 各 720 cells，完整 `<1` 清单分别 **503** 与 **465**。

| CPU | layout | whole-API 等权几何均值 | 最低–最高 | `<1` / 180 |
|---|---|---:|---:|---:|
| 4/P | old_new | 0.9859 | 0.3975–2.2957 | 124 |
| 4/P | new_old | 0.9672 | 0.4132–2.1229 | 124 |
| 24/E | old_new | 0.9076 | 0.4433–2.5725 | 129 |
| 24/E | new_old | 0.9397 | 0.4520–2.5512 | 126 |

不可省略的负条件包括：

- P/full n=64、offset=7、old_new **0.3975×**（相对于配对参照 new 时间约增加 151.58%）；P/full n=63、offset=0 两布局 **0.3997× / 0.4132×**。
- E/full n=32、offset=7 两布局 **0.4433× / 0.4557×**；E/random n=1033、offset=0 **0.4632× / 0.4648×**。
- E/zero_first_word n=1033、offset=7 **0.4502× / 0.4520×**。
- null 在跨长度/偏移/布局等权分组中的描述性几何均值 P **0.8217×**、E **0.7900×**，并非普遍受益；n=1048579 的 random/zero_first_word/zero_prefix 均保留明显损失。
- n<32 的 fallback 行未删除。n=33/65 random 的约 2× 局部正项不抵消上述条件，不能据此后验选择阈值或再次 screen。

完整正负项在归档内 `single-pass-screen-01/screening/summary.csv`；完整负项在 `compress_u32-all-negative-cells.csv` 与 `population-all-negative-cells.csv`。报告和原始 CSV 未被复算覆盖。

## 为什么少一遍扫描仍会更慢

源码与实际 benchmark ELF 的静态复审表明：全满 32 行、offset=7 在 streaming 里先消耗一行头部，余下 31 行进不了向量组，全部逐项复制；基线则在已知全满后一次复制。全零长输入用每轮 8-byte 比较扫描替代基线展开的每轮 64-byte population，并新增最大写入范围的别名检查。混合输入则每 32 行重新限定 `group_end`，每个非空向量需要选择完整或精确写入；基线的限制主要在整次调用的输出末端。

这些路径和新增分支有实际对象证据，但不把具体耗时增幅分摊到未测量的分支预测、maskstore 吞吐或指令缓存。实际 u32 符号 2255→4139 B，两个版本栈预留同为 0x68，不能解释成栈帧扩大。后续从基线研究更小的循环简化或独立原语，不修补该大分支来后验挑选长度。

## population 与 AA 的解释边界

实际两个布局中的 old/new population 四符号均 **512 B、机器字节相同**，SHA256 `9667533354ff073078d66bf62836b2104fd70cf1a8ebf7841ab918b391aada42`。population 分组几何均值分别 0.9567、1.0367、0.9703、1.0280（顺序同上表），负项分别 93、97、164、111。

这些偏移是布局/采样观察，**不是 population 算法改善**，不用于后验修正 compression 比率。留存 driver 源码及全部 check/raw CSV 的 AA 地址均对应实际 ELF 的 old **同一地址**，只观察采样/顺序/缓存/噪声，**不是独立布局 control**。AA 接近 1 不足以把全部 old/new 差异归因于算法。

## 不得扩大结论

只有一次、单主机、每 CPU/layout 一个进程的固定矩阵初筛；没有置信区间或正式统计显著性，`<1` 数量不等于显著回退数量。等权几何均值不是生产工作负载收益估计，小输入还包含公共调用开销和代码布局影响。

没有原地、精确 count 容量、u64/其他类型性能，也没有 Highway 对照。u64 exact-store 静态 lowering 与明显体积增长的限制仍在原报告中保留。独立复核确认的是保存数据、代码/产物和记录的一致性，不能仅凭 hashes 重新证明历史 Git 来源、运行事件或环境事实。完整源快照不等于封装了编译器/系统 SDK 或全仓库 build graph；本次只承诺数据/静态 portable replay。

原五份 SHA 清单仅有 436 条声明、390 个独立文件，prototype 中 129/197 文件（包括 97 个 baseline 源和部分 IR/静态输出）未列入历史清单；此次保留这些原文件并以新增根 `SHA256SUMS` 完整封存，不伪造历史冻结覆盖。

归档包含**全部现存原始日志**，但不补造原来未单独保存的输出：benchmark 的 115 条命令共 230 路 stdout/stderr，17 路有独立文件，101 路由保留源/manifest 内存重建核对 digest，112 路仅有空流 hash；66 CLI checks 仅有 aggregate log。screen 八条命令的全部 16 路输出均保留。不能把重建流、空 hash 或 aggregate log 宣称为另有逐子命令原始记录。

**所有证据支持保留并分析负结果，不支持生产准入、总体加速或行业领先声明。**
