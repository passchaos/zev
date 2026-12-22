# AVX2 三通道字节交错写入

`Block(u8, .{ .fixed = 32 }).storeInterleaved(3, …)` 与 `i8` 对应入口在 x86-64 LLVM AVX2 目标上使用固定的重排网络。每个 128 位 lane 独立处理 16 个像素。先旋转第二、第三通道，使三个输出片段分别使用同一组槽位边界，再用同一个 `VPSHUFB` 掩码生成三个 16 字节片段。最后合并两个 lane 的六个片段，写出恰好 96 字节。入口继续按帧验证目标容量，并支持字节对齐。[实现](../../src/interleaved/x86.zig) · [Highway 三通道写入](https://github.com/google/highway/blob/cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66/hwy/ops/generic_ops-inl.h#L2008)

`test-interleaved` 在 x86-64-v3 的 Debug 和 ReleaseSafe 各 7 项通过，消费测试 ReleaseSafe 另通过 4 项。新增用互不相同的有符号和无符号字节检查全部 96 个输出位置，并覆盖目标紧贴保护页、偏移一字节和首尾哨兵。ReleaseSafe 使用 LLVM AVX2 实现，Debug 使用原版 Zig 自托管后端的通用实现。AArch64 Linux ReleaseSafe 也在 QEMU 通过 7 项布局回归。

独立 `zev_rgb32_store` 入口在同一 x86-64-v3 ReleaseFast 配置下从 90 条指令降到 47 条，其中 `VPSHUFB` 从 9 条降到 3 条。两份对象均通过 x86-64-v3 指令许可与叶函数检查。[指令与对象摘要](avx2_rgb_store/codegen.json)

## PNG 索引展开

沿用相同的固定 PNG、imx 与 Highway 源码。当前 Zev 与基线 `9357c77` 使用同一查表实现及 RGB 消费循环，比较三通道写入路径。五进程各 20 轮，共 32,000 条逐字节校验的配对计时。记录制表与仅展开两种范围，实测固定在 i9-13900K 的逻辑核 6。[AVX2 全宽查表基准](palette_lookup_x86.md) · [原始样本](avx2_rgb_store/samples.ndjson.gz) · [逐进程统计](avx2_rgb_store/summary.json.gz)

| 预制表输入 | imx | Highway 全宽 | Highway gather | Zev 优化前 | Zev 优化后 |
|---|---:|---:|---:|---:|---:|
| 16 色原图，297 像素 | 71.30 ns | 33.65 ns | 51.54 ns | 32.58 ns | 21.96 ns |
| 35 色原图，297 像素 | 73.44 ns | 53.18 ns | 52.87 ns | 49.45 ns | 38.57 ns |
| 16 色缓存内重放，9,504 像素 | 2.134 µs | 0.852 µs | 1.679 µs | 0.972 µs | 0.638 µs |
| 35 色缓存内重放，9,504 像素 | 2.159 µs | 1.475 µs | 1.702 µs | 1.515 µs | 1.147 µs |

两份缓存内重放相对本次最快 Highway 路径的配对加速分别为 1.336×、1.271×。五个进程的 95% 区间跨度分别为 1.315–1.397、1.234–1.326。计入制表后，两张原图相对最快的 Highway 路径仍分别有 1.225×、1.163× 的配对收益。15 像素前缀由 Highway gather 领先，19.46M 像素重放的 Highway 比较区间跨过持平。整次 PNG 解码和其他 CPU 的收益仍待验证。

imx 随后通过固定 32-lane 的公开 PNG 解码对照验证三通道写入。四张整图的预制表展开几何平均为 1.388244×，完整解码为 1.018704×。[imx 配对回执](imx_png_rgb_store.md)

在 Zev `c9b59bc` 的工作树运行本组五路对照。

```sh
python3 tools/benchmark_palette_lookup.py --imx ../imx --highway /path/to/highway \
  --zev-before 9357c77 --cpu 6 --output /tmp/zev-rgb-store
```
