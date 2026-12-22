# 共享解码回调的短行 PNG 对照

原实测的 8×383 负样本同时改变了 ELF 与解码行调度。新实验从 imx `928db82d4` 的隔离工作树构建一份 ReleaseFast 和一份 ReleaseSafe 制品。每个制品内，所有方案使用同一个 `readRawSampleRows` 实例和同一个行回调。每帧根据运行时模式选择一次函数指针，逐行通过相同 ABI 调用。输入、解码器、制表及词表不随模式改变。用两份原样的 `word` 调用检查 A/A。实验用的是额外的共享回调设计，因此各绝对时间属于本次构建。[隔离补丁](imx_png_gather_same_elf/consumer.patch) · [构建记录](imx_png_gather_same_elf/build.json) · [同制品反汇编](imx_png_gather_same_elf/codegen.json)

- `word` 使用 imx 原有整数词展开。
- `gather` 使用通用正向 gather 循环。
- `fixed8` 对宽度恰为 8 的行直接读取 8 个索引，执行一次 gather 和一次 `storeU24Le`。
- `scalar8` 在同一宽度用 8 次标量词读取，再用同一个 `storeU24Le`。较宽候选行沿用 `gather`。

`storeU24Le` 是通用 `Block(u32, width)` 原语。从每个词按小端顺序取低 24 位，恰好写入 3×N 字节。通用路径按字节提取三通道，再复用精确交错写入。LLVM AVX2 的 8-lane 路径复用现有 RGB 例程的掩码，在一次全宽 `VPSHUFB` 后完成 16+8 字节写入。`fixed8` 的完整函数为 58 字节，包括一条 `VPGATHERDD` 和返回前的 `VZEROUPPER`。

x86 LLVM Debug 和 ReleaseSafe 的 9 项布局测试在真机和 QEMU 上各通过一次，包含所有固定宽度、编译期求值、忽略高字节及保护页。RGB24 消费例程通过 Debug 双侧保护页回归。AArch64 大小端的专门运行测试也通过。

## 同制品配对

复用原 PNG 样本和冻结迭代数。i9-13900K 逻辑核 8 交错 20 轮，原逻辑核 6 复跑 30 轮。两批使用同一 ELF。每轮轮转并反转模式顺序，比较配对中位数。两批都在 32 张 PNG 上各验证 65 条 ReleaseSafe 路径，每条覆盖四种模式，并核对词表、像素、索引和逐对分配指标。[CPU 6 原样本与审计](imx_png_gather_same_elf/cpu6) · [CPU 8 原样本与审计](imx_png_gather_same_elf/cpu8)

| 8×383 Kodak | 同实现 A/A | 通用 gather | 固定 8 gather | 固定 8 标量 |
|---|---:|---:|---:|---:|
| CPU 6 行展开 | 0.99976× | 1.68474× | 2.04704× | 1.60373× |
| CPU 6 整次解码 | 1.00180× | 1.04111× | 1.06571× | 1.05399× |
| CPU 8 行展开 | 0.99994× | 1.68936× | 2.09767× | 1.74798× |
| CPU 8 整次解码 | 0.99897× | 1.04001× | 1.05904× | 1.05715× |

在 CPU 6，固定 8 gather 相对通用 gather 的整解配对比为 1.01991×，95% 区间为 1.00967–1.02365×。同一图像的三条候选整解区间都高于持平。原 7 像素展开和 35 色制表两个控制的中位数均在 1% 内。保留 CPU 8 的 8 像素灰度展开 A/A 0.97282×，该噪声未出现在 CPU 6 的同一行。原跨 ELF 的 0.965569× 结果仍随原回执保存。共享调度与相同调用边界下，原负样本的三条候选均快于 `word`，这些数据还不足以给原两个独立 ELF 的差异逐项分摊成本。[原测量](imx_png_gather.md)

从 `928db82d4` 的隔离 imx 工作树应用 `consumer.patch`（`git apply --unidiff-zero`），按构建记录生成两个制品。语料及冻结计划沿用 [原始回执](imx_png_gather.md) 中的复跑入口。从 Zev 根目录执行如下命令。

```sh
taskset -c 0 python3 tools/benchmark_imx_png_gather.py --worker /path/to/control \
  --audit /path/to/audit --fixtures /path/to/fixtures --plan /path/to/plan.json \
  --cpu 6 --rounds 30 --output /tmp/zev-imx-gather-shared
```
