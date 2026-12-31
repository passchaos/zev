# imx PNG 解码中的 AVX2 字节查表

imx 的本地实验 `965b09355402130596782ee15f3d7b6745458299` 在 `PngDecoder.init` 与 `decodeInto` 的不透明 indexed8 RGB 路径接入 Zev。两套消费程序使用相同的逐行展开代码，分别链接 `b8b2080` 和 `9357c77`。每次解码准备一次平面调色板。证据来自 imx 本地证据提交 `d4fb036acc8564f83737d825d819104db01b3c7b`。[原始收据](archives.md) (`imx_png_lookup/receipt.tar.gz`)

ReleaseSafe 路径计数证实两个 33×9 用例每次解码各执行 9 块，两个 641×383 Kodak 用例各执行 7,660 块。原 35 色透明 PNG 与原 16 色 4 位 PNG 作为对照。独立回放验证 820 对采样、1,640 份与 Pillow 一致的像素和索引签名，以及逐对相同的堆分配指标。A/B 峰值 RSS 最大比率为 1.007267×。

配对结果来自 i9-13900K 的逻辑核 6，Zig 0.16 ReleaseFast x86-64-v3。每行 41 对，完整解码包括初始化、inflate、反滤波、制表和输出。[原始样本和环境](archives.md) (`imx_png_lookup/receipt.tar.gz`)

| 用例 | 预制表展开 | 展开 95% 区间 | 完整 PNG 解码 |
|---|---:|---:|---:|
| 16 色，33×9 | 1.040094× | 1.038570–1.151871 | 0.999034× |
| 35 色，33×9 | 1.022818× | 1.017380–1.032014 | 0.996534× |
| Kodak 32 色，641×383 | 1.043570× | 1.042050–1.046574 | 1.003449× |
| Kodak 48 色，641×383 | 1.015588× | 1.012840–1.016918 | 1.001641× |
| 几何平均 | 1.030451× | | 1.000161× |

35 色原索引面以不透明 indexed8 重新封装后，展开中位数为 110.26 → 108.19 ns。两条实测符号各以一条 `VPADDUSB` 将越界检查合入字节排列，旧路径各有三条 `VPAND`。四个目标的整次解码变化在 −0.35% 至 +0.35% 之间。

在 Zev 仓库根目录解包并校验原始记录。归档的 SHA-256 为 `2ec283e0f9f7bb5dbc112b0c1de69471e2f4e722689bc200864d830f77b08493`。

```sh
receipt_dir=$(mktemp -d)
tar -xzf docs/evidence/imx_png_lookup/receipt.tar.gz -C "$receipt_dir"
python3 -B "$receipt_dir/tools/benchmarks/png_zev_lookup/verify.py" \
  "$receipt_dir/docs/evidence/png-zev-lookup-2026-12-22"
```

## Debug LLVM 编译修复

imx 的最小 32/64 项消费者在两套旧 Zev 版本及 `177ebd5` 上都会触发 Zig 0.16 LLVM verifier。Debug 会为保存到局部变量的 intrinsic 指针生成 `store ptr @llvm.x86.…`，LLVM 只接受直接调用。AVX2/VBMI 全宽查表、AVX2 RGB 写入与 masked gather 使用直接调用后可继续在 Debug 生成对应 SIMD 指令。

最小复现编译通过后，使用 imx 固定工件的原命令与依赖重编完整 Debug LLVM 消费程序，实际通过 10 个展开和解码用例，输出签名与 Pillow 清单一致。Zev 的 Debug AVX2 六个查表入口在真机和 QEMU 上分别验证 1,536 个输入，RGB 写入、掩码 gather 和 RGB24 保护页测试也在两种环境通过。带和不带 VL 的 VBMI Debug 制品均已构建并检查指令。与 `177ebd5` 相比，三种配置的 ReleaseFast 查表及 AVX2 RGB/gather 夹具共 22 个符号的指令字节完全一致。[imx Debug 执行](imx_png_lookup/imx_debug.json) · [Zev Debug 与 ReleaseFast 证据](imx_png_lookup/debug_codegen.json)

imx 随后固定历史依赖重放三个 PNG 消费实验，共校验 256 份 Debug 签名。[imx 独立 Debug 回执](imx_png_debug.md)
