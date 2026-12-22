# AVX2 全宽字节查表与 RGB 展开

AVX2 每次查找 32 个结果字节。32/64 项表先用一次无符号饱和加法将越界索引的最高位置一，再由 `VPSHUFB` 直接置零。偏移量是 16 的倍数，合法索引的块内位置保持不变。`VPBLENDVB` 用原索引的高位选表块。128 项表的越界索引本身已经置最高位。

`tests/lookup_codegen.zig` 实际调用 16/32/64 字节单表与双表的六个最终符号。每档遍历 1,536 输入，每个结果 lane 都遇到所有 256 个索引。本机原生执行 x86-64-v3，QEMU 执行 x86-64 baseline、v3 和 AArch64 NEON。最终 Linux ELF 的 baseline、v3、v4 及 VBMI 带或不带 VL 五种配置均检查指令的实际编码和特性要求。VBMI 的执行与吞吐仍需支持该特性的硬件。[最终指令证据](palette_lookup_x86/codegen.json)

## 真实索引面上的配对对照

在 i9-13900K 的逻辑核 6 上，以 Zig 0.16.0 ReleaseFast 测量同一 RGB8 契约。imx `37d2bee3` 提供固定的 16 色和 35 色 PNG 索引面及原始 `expandRgbWords`。Highway `cf2ce3b1` 使用 GCC 13.3.0 的静态 AVX2，比较全宽查表加 `StoreInterleaved3`，以及 packed `GatherIndex` 加精确 24 字节写入。Zev 的当前与 `b8b2080` 版本共享同一个 32 像素消费循环，分别使用 32 项和 64 项逻辑表。五条路径都对越界索引写黑，并使用相同的 RGB8 输出长度。原始源文件和制品摘要保存在报告中。[Highway 全宽查表](https://github.com/google/highway/blob/cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66/hwy/ops/x86_256-inl.h#L5749) · [Highway 对照实现](../../bench/palette_lookup/highway.cc)

32 个形状包括整张索引面、7–65 像素的前缀、包含全部字节索引的输入以及两种重放规模。5 个进程各交错采 20 轮，共 32,000 条计时。每次采样前用互补字节填充输出，采样后与标量参考逐字节比较并核对两侧哨兵。表中是调色板已准备好时各进程中位数的中位数。[原始样本](palette_lookup_x86/samples.ndjson.gz) · [逐进程统计与构建记录](palette_lookup_x86/summary.json.gz)

| 输入 | imx | Highway 全宽 | Highway gather | Zev 优化前 | Zev 饱和偏移 |
|---|---:|---:|---:|---:|---:|
| 16 色 32 像素 | 8.77 ns | 6.57 ns | 6.12 ns | 4.31 ns | 3.98 ns |
| 16 色 297 像素 | 136.34 ns | 50.38 ns | 65.91 ns | 51.38 ns | 48.89 ns |
| 35 色 297 像素 | 73.29 ns | 56.66 ns | 56.53 ns | 54.53 ns | 52.70 ns |
| 16 色 9,504 像素 | 4.337 µs | 1.339 µs | 2.159 µs | 1.515 µs | 1.416 µs |
| 35 色 9,504 像素 | 2.211 µs | 1.521 µs | 1.778 µs | 1.605 µs | 1.547 µs |

35 色原图的配对加速为旧版 Zev 的 1.036×、Highway gather 的 1.073×。五个进程中 Highway gather 对 Zev 的各 95% 区间均高于 1，区间总跨度为 1.030–1.080。计入制表时两种全宽实现分别为 79.41 ns 和 79.24 ns，区间跨过持平。16 色原图与 Highway 全宽的区间也跨过持平。两份 9,504 像素重放均由 Highway 全宽领先，部分短前缀由 gather 领先。19.46M 像素重放未出现稳定提升。计时范围是 RGB 索引展开，尚未覆盖整次 PNG 解码。

imx 后续在公开 PNG 解码入口复验了 `b8b2080` 和 `9357c77`。四个目标的展开配对几何平均为 1.030451×，完整解码为 1.000161×。[下游回执与 Debug 修复](imx_png_lookup.md)

在 Zev `9357c77` 的工作树运行本组五路对照。

```sh
python3 tools/benchmark_palette_lookup.py --imx ../imx --highway /path/to/highway \
  --cpu 6 --output /tmp/zev-palette-x86
```

运行需要 Pillow、GNU `size` 和支持 x86-64-v3 的 CPU。脚本从 Git 读取固定的 imx 与 Zev 基线源码。`--cpu` 使用本机可用的逻辑核编号，Highway 工作树检出报告中的版本。
