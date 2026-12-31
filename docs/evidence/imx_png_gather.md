# imx 短行 PNG RGB gather 复验

imx 实验源 `928db82d4e176106336b2824c884afcbbf56e95d` 固定 Zev `177ebd5` 和已有的 256 项 `RgbWordLookup`。候选只在不透明、非交错 indexed8 PNG 的 8–31 像素正向普通行上使用 gather。实验回执来自 imx `ffdfd2ffe9d07fd7ee11bd25cda475d2d859aa36`。[完整归档](archives.md) (`imx_png_gather/receipt.tar.gz`)

独立回放核对了 29 个计时行、2,378 对和 4,756 份输出签名。ReleaseSafe 在 32 个 PNG 上验证每臂 65 次实际选路，保护页覆盖每臂 16,896 组长度及索引，候选另覆盖全部 256 种掩码。缺失项写黑，候选行回调到达 `VPGATHERDD` 和精确 16+8 字节写入。计时使用 i9-13900K 逻辑核 6、Zig 0.16 LLVM ReleaseFast x86-64-v3。

| 输入 | 预制表行展开 | 完整 PNG 解码 |
|---|---:|---:|
| Kodak 8×383，64 色 | 2.423144× | 0.965569× |
| Kodak 16×383，256 色 | 1.936848× | 0.990582× |
| Kodak 31×383，64 色 | 1.572496× | 1.032790× |
| 十个命中目标的几何平均 | 1.854417× | 1.013111× |

三条 A/B 时间未达门禁。7 像素对照展开为 0.977400×，35 色制表为 0.970258×，8×383 完整解码为 0.965569×，其 95% 区间为 0.964007–0.969316×。全部 A/A 行通过，A/B 分配指标逐对一致，峰值 RSS 最大比率为 1.01453×。制表结果的 1,024 字节逐位相同。409 字节制表符号的两字节差异位于 `memset` 相对位移，`memset` 函数体相同。

两份原始 ELF 的解码调度布局不同。基线路径将行调度内联进 `decodeIndexedViaRawSamples`，候选有单独的 `readRawSampleRows` 实例。隔离行展开还把候选内联进整图循环，而完整解码逐行调用展开。因此需要共享解码调度与调用边界来定位退化来源。当前 imx 证据记录的生产提交 `77391436f` 使用其自有 PNG 展开。

归档 SHA-256 为 `9ea1ae5ae9beb64be2242a09bcd10a4b774b535f63ce5ed44c59952edb56babd`。可在 Zev 根目录离线复算。

```sh
receipt_dir=$(mktemp -d)
tar -xzf docs/evidence/imx_png_gather/receipt.tar.gz -C "$receipt_dir"
python3 -B "$receipt_dir/tools/benchmarks/png_zev_gather/verify.py" \
  "$receipt_dir/docs/evidence/png-zev-forward-gather-2026-12-22"
```
