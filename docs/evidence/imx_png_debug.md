# imx 的 Zig 0.16 LLVM Debug 复验

imx 提交 `5550d36db369cb2ad1aed8af4e8e0b2545f66c25` 固定 Zev `b24460a` 与原 Vort、Spectra、Parz、Harnessz 快照，在 x86-64-v3 用 `-fllvm -ODebug` 重编三个 PNG 消费实验。已独立核对 256 份 Debug 签名、两种查表宽度与 gather 的选路计数，以及三份历史实验的全部 15 个 Release 工件摘要。[原始回执](archives.md) (`imx_png_debug/receipt.tar.gz`)

| 消费路径 | Debug 验证 |
|---|---|
| 32/64 项查表 | 原样代码 10 项通过 |
| RGB3×32 写入 | 原样代码 58 项，通过额外调试选路与边界验证后另通过 58 项 |
| 前向 gather 的原 imx 打包代码 | 本地保存 `llvm.x86.avx2.pshuf.b` 指针，LLVM verifier 拒绝 |
| 调整为直接调用的前向 gather | 每臂 65 项及 16,896 组保护页通过，gather 臂另通过 256 种掩码 |

局部 Debug 补丁覆盖四个实验源文件，开启计数、边界校验和保护页入口，并采用 Zev 示例中的直接 intrinsic 调用。三份既有性能证据的 820、2,788 和 2,378 对可分别用原归档复算。归档 SHA-256 为 `9954923b80acac11a2bd047919f1cbf4c866c3c84b999681166a60a321b0a88a`。[查表](imx_png_lookup.md) · [RGB32](imx_png_rgb_store.md) · [gather](imx_png_gather.md)

随后从 `ffdfd2ffe` 的隔离源码删除本地 RGB24 指令序列，改为调用 Zev `697d274` 的公共 `storeU24Le`。仍使用同一组固定依赖和 Debug 检查。两臂各 65 项输出与路径验证、16,896 个保护页用例以及 gather 臂的 256 种掩码全部通过。[公共 API 补丁](imx_png_debug/public-u24.patch) · [构建与重放记录](imx_png_debug/public-u24.json.gz)
