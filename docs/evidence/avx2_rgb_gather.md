# AVX2 掩码 gather 与短 RGB 展开

`Block.gatherAvx2` 在 x86-64 LLVM AVX2 目标上支持 4 或 8 个 `u32`、`i32` 或 `f32` lane。活跃下标须小于切片长度且不超过 `maxInt(i32)`，以匹配 `VPGATHERDD` 的有符号下标。失活下标可为任意 `u32`，对应 lane 由硬件跳过访存并逐位保留 `fill`。通用 `Block.gather` 接收 `usize` 下标。[接口和指令](../../src/ops/gather_x86.zig)

原生 x86-64-v3 和 QEMU 各执行了全部 816 组 4/8 lane 掩码及元素类型组合。在受保护页之间寻址，并让失活下标指向相邻保护页，验证空切片、浮点 NaN 位模式与符号零。RGB 消费路径另在两种环境各验证 0–65 像素、全部 256 个索引起点，共 16,896 组。输入和输出尾部都紧贴保护页。元素、宽度、缺少 AVX2、自托管后端四项编译拒绝也通过。[gather 保护页](../../tests/guard_pages.zig) · [RGB 精确边界](../../bench/palette_lookup/packed_avx2.zig)

## PNG RGB8 对照

消费路径复用 imx `37d2bee3` 的 256 项打包词表，缺失调色板项展开为黑色。每批零扩展 8 个索引，调用 `gatherAvx2`，用一条 `VPSHUFB` 重排字节，再用 `VPBLENDD` 合成前 16 字节并精确写出 16+8 字节。Highway 的打包对照使用相同的词表与精确写入边界。Zev `c9b59bc` 的三通道平面查表循环也作为对照。两套真实 PNG 索引面分别覆盖完整图、短前缀、全部字节索引和两种重放规模。

实测为 i9-13900K 逻辑核 6，Zig 0.16.0 ReleaseFast，Highway `cf2ce3b1` 使用 GCC 13.3 静态 AVX2。正式采样关闭 GCC 默认的 CET 入口插桩，两条实测 gather 符号均通过 x86-64-v3 指令审计。打包片段中，旧对照的两次移位和一次 OR 由一次 `VPBLENDD` 完成。五个独立进程各交错 24 轮，32 个形状和两种计时范围共 46,080 条样本。每个样本做逐字节比较和哨兵检查。[原始样本](avx2_rgb_gather/samples.ndjson.gz) · [配对统计](avx2_rgb_gather/summary.json.gz) · [实测制品 ISA](avx2_rgb_gather/codegen.json)

| 预制表输入 | Zev `c9b59bc` | imx | Highway gather | Zev gather |
|---|---:|---:|---:|---:|
| 16 色，8 像素 | 4.43 ns | 3.07 ns | 2.25 ns | 1.84 ns |
| 35 色，8 像素 | 4.20 ns | 2.91 ns | 2.12 ns | 1.74 ns |
| 16 色，16 像素 | 6.97 ns | 5.21 ns | 2.95 ns | 2.56 ns |
| 35 色，16 像素 | 7.98 ns | 5.00 ns | 3.07 ns | 2.66 ns |
| 16 色，63 像素 | 13.65 ns | 15.78 ns | 9.79 ns | 9.54 ns |
| 35 色，63 像素 | 15.77 ns | 16.51 ns | 10.44 ns | 10.30 ns |

8 像素对 Highway gather 的配对加速为 1.21–1.22×，16 像素为 1.15×，对应各进程的 95% 区间都高于 1。31 像素的配对中位数约 1.10×，16 色的一个区间跨过持平。计入制表时，256 项打包词表的成本让短输入仍更适合平面表。16 色缓存内重放也由平面查表领先。收益适用于已准备好打包表的调用，整次 PNG 解码仍需下游复验。

imx 在公开 PNG 解码入口复验后，十个命中目标的行展开几何平均为 1.854417×，完整解码为 1.013111×。8×383 完整解码的负样本已归档。[imx 完整回执](imx_png_gather.md)

```sh
python3 tools/benchmark_palette_lookup.py --imx ../imx --highway /path/to/highway \
  --zev-before c9b59bc --cpu 6 --output /tmp/zev-packed-gather
```
