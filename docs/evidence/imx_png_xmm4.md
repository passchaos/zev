# 四 lane U24 写入与双 XMM gather

`Block(u32, .{ .fixed = 4 }).storeU24Le` 在 x86-64 LLVM SSSE3 目标使用固定 16 字节 `@shuffle`，低 12 字节组成四组 RGB24。复用同一个 XMM 结果，精确写入 8+4 字节。独立 ReleaseFast 入口在 x86-64-v3 由 94 降至 30 个指令字节，只含一条字节排列。在 `baseline+ssse3` 下由 108 降至 33 字节，通过实际编码审计。[最小指令子集与 v2/v3](imx_png_xmm4/codegen.json)

在旧同 ELF 实验基础上，新增两种双 XMM 内核。两者均把八个索引分成两次四路 gather，采用相同的掩码、行回调、调色板、解码器和输出边界。`xmm_base` 用原通用三通道方式写入，`xmm4` 用新的四 lane 写入。优化后真实消费者从 214 降到 86 个指令字节，包含两条 `VPGATHERDD`、两条 `VPSHUFB` 与两组 8+4 字节存储，机器码无 `VZEROUPPER`。[运行制品审计](imx_png_xmm4/codegen.json) · [隔离补丁](imx_png_xmm4/consumer.patch)

在 i9-13900K 逻辑核 6、Zig 0.16 LLVM ReleaseFast x86-64-v3 下，六个计时形状、七种采样模式交错 28 轮。ReleaseSafe 在 32 个 PNG 上用六种内核核对各 65 条选路及完整输出。采用与 [旧同 ELF 对照](imx_png_gather_same_elf.md) 相同的基线输入与冻结迭代数。包括灰度 7 像素展开与 35 色制表两个控制。所有 A/A 配对中位数落在 0.98194–1.00624×。[原始样本](imx_png_xmm4/samples.ndjson.gz) · [逐项统计](imx_png_xmm4/summary.json) · [实际选路](imx_png_xmm4/route_audit.json.gz)

| 输入 | 优化 XMM 相对通用 XMM | 95% 区间 |
|---|---:|---:|
| 灰度 8×9 行展开 | 1.81234× | 1.77748–1.82740 |
| 灰度 8×9 整次解码 | 1.01132× | 1.00089–1.01612 |
| Kodak 8×383 行展开 | 1.87849× | 1.86288–1.90467 |
| Kodak 8×383 整次解码 | 1.02120× | 1.01554–1.03030 |

Kodak 8×383 在本次制品中，优化 XMM 整解对 imx `word` 为 1.05066×，固定 8 标量打包为 1.05452×，固定 8 YMM 为 1.00089×（95% 0.99139–1.01797）。固定 YMM 仍在本次独立行展开领先。上一制品的 YMM 整解数据为 1.06571×。两批的代码布局不同，均保留配对结果供 imx 接入核对。

x86-64-v2 LLVM Debug 和 v3 ReleaseSafe 的 9 项布局测试在真机与 QEMU 上各通过一次，新增 4-lane 目标紧贴保护页的精确写入检查。AArch64 大端 QEMU ReleaseSafe 的 U24 通用路径也通过。

从 `928db82d4` 的隔离 imx 源码应用 `consumer.patch`（`git apply --unidiff-zero`），按 [构建记录](imx_png_xmm4/build.json) 生成两种优化等级。使用原样本和计划，在 Zev 根目录运行。

```sh
taskset -c 0 python3 tools/benchmark_imx_png_gather.py --worker /path/to/control \
  --audit /path/to/audit --fixtures /path/to/fixtures --plan /path/to/plan.json \
  --xmm --cpu 6 --rounds 28 --output /tmp/zev-imx-xmm4
```
