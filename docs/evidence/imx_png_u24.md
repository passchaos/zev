# 生产短行 PNG 中的 U24 写入复验

imx `3a12ebc22c4ece9f8296ab5d34472911e8c9b3ad` 从生产基线 `83cc6291f` 验证 Zev `697d274b0dc2fcbdf2347218e91aac7f5354a2a6`。两个生产探针保留 `PngDecoder.init` 和 `decodeInto` 的路径，候选将私有八词写入替换为 `storeU24Le`。两个 493 字节回调的归一化指令和 RIP 相对常量一致，完整 stripped ELF 的哈希不同。 [原始回执](archives.md) (`imx_png_u24/receipt.tar.gz`)

在 i9-13900K CPU 6 上，四个生产目标的完整解码几何平均为 **0.999390×**，Kodak 8×383 为 0.999289×。四个目标及一个对照的 A/A 与 A/B 耗时和 RSS 门限均通过，最大 A/B 峰值 RSS 比为 1.008671。

同 ELF 的五种实现共享帧预检、行读取器、回调 ABI 和调色板。对恰好八像素的行，`fixed8` 直接读取八个索引并执行一次 gather，再调用与 `u24` 相同的写入原语。实测的 `fixed8` 例程为 58 字节，有一处 gather 指令，通用 U24 展开有三处。

| Kodak 8×383，候选相对基线 | CPU 6 | CPU 8 |
|---|---:|---:|
| fixed8 / U24，逐行展开 | 1.213964× | 1.210590× |
| fixed8 / U24，完整解码 | 1.008752× | 1.014435× |
| fixed8 / U24，完整解码的 95% 区间 | 1.006778–1.011436 | 1.010139–1.016747 |
| fixed8 / word，完整解码 | 0.945591× | 1.083289× |
| scalar8 / word，完整解码 | 1.038763× | 1.071229× |
| U24 / current，完整解码 | 0.995073× | 0.997931× |

`U24 / current` 的两个完整解码区间均覆盖持平。固定八像素改善了两核的通用 U24 展开，和原 `word` 路径相比，完整解码仍有两种方向。较早跨 ELF 的 0.965569× 样本及其复验分别保存在原报告中。 [原对照](imx_png_gather.md) · [同 ELF 对照](imx_png_gather_same_elf.md)

离线重放核对了生产的 310 对、65 个完整签名，同 ELF 的 1,960 个计时输出和 65 行 × 5 种模式审计。另从原始样本复算了配对区间和 RSS。保留的 Debug LLVM 与 ReleaseSafe 进程各重跑通过 168,960 个 RGB 保护页组合和 512 个忽略高字节用例。

归档 SHA-256 为 `4e42ef67d5472c395ca2be8c258d58703514cd9407d1126644487eaf43cf29fa`。从 Zev 根目录执行离线核对。

```sh
receipt_dir=$(mktemp -d)
tar -xzf docs/evidence/imx_png_u24/receipt.tar.gz -C "$receipt_dir"
python3 -B "$receipt_dir/tools/benchmarks/png_zev_u24/verify.py" \
  "$receipt_dir/docs/evidence/png-zev-u24-2026-12-22"
```
