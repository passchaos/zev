# 整段位图压缩

`compressBitmapInto` 按低位优先的位图选出源元素，保持原顺序和位模式。调用方提供输出容量，函数返回实际写入数。写入前缀可以与源同起点，也可以与源不相交。范围、容量和重叠检查在写入前完成。AVX2 + POPCNT 的 32 位和 64 位路径每次读取 32 个有效位，完整向量写入始终位于最终写入前缀内，相同字节的长连续段按段跳过或复制。 [公共实现](../../src/bitmap_compress.zig)

## 压缩内核

在 i9-13900K 的 CPU 6、8、18、20 上用 Zig 0.16.0 和 Clang 21 构建同一 x86-64-v3 ELF。两种链接顺序各用三个进程、每进程 24 轮。每轮重新准备输入与目标缓冲区，校验返回值、目标有效前缀、未使用容量和两端哨兵。Zev 公共 API 计入范围、置位数、容量和重叠校验。标量和 Highway 适配器接收已知正确的置位数。Highway 固定在 `cf2ce3b1`，每轮取 `CompressBlendedStore` 与可整向量写入时使用 `CompressBits` 的较快结果。Arrow C++ 20.0.0 的原样 `SpacedCompress` 仅对独立缓冲区计时。 [输入、构建和原始样本](archives.md) (`compress_bitmap_into/bulk.tar.gz`)

| 输入 | 原地，较快 Highway / Zev | 独立，较快 Highway / Zev | 独立，Arrow C++ / Zev |
|---|---:|---:|---:|
| Chicago DOUBLE，10,000 行 | 1.552–2.246× | 1.250–2.005× | 5.573–7.433× |
| Chicago 无损 INT32 投影，10,000 行 | 1.190–1.466× | 1.045–1.347× | 11.273–13.083× |
| cuDF INT16 拓宽到 INT32，9,431 行 | 1.037–1.328× | 0.902–1.120× | 2.214–2.732× |
| cuDF DOUBLE 和 TIME64 两列，各 1,000 行 | 1.442–2.099× | 1.377–2.349× | 3.994–5.468× |
| 32 位，1,048,579 行，半密度随机 | 0.926–1.297× | 0.865–1.131× | 10.973–14.222× |
| 64 位，1,048,579 行，半密度随机 | 0.982–1.640× | 1.055–1.402× | 5.885–6.527× |
| 32 位，1,048,579 行，连续段 | 1.564–2.062× | 1.520–2.122× | 0.988–1.021× |
| 64 位，1,048,579 行，连续段 | 1.744–2.538× | 1.986–2.543× | 0.994–1.012× |

比值是各核、各链接顺序的配对中位数范围。32 位百万行半密度在两个 P 核均由 Highway 领先，原地的比值为 0.926–0.931×，独立的比值为 0.865–0.907×。523 行全空输入相对有置位数的 Highway 适配器为 0.371–0.430×。独立连续段的吞吐与 Arrow C++ 接近。 [完整分层](archives.md) (`compress_bitmap_into/bulk.tar.gz`)

## Parquet 写入

单列、单 row group、无压缩 PLAIN 写入使用 Arrow C++ 20.0.0 的公开 `parquet::TypedColumnWriter::WriteBatch`。同一 ELF 只切换写入前的压缩函数。A/A 使用原样 `SpacedCompress`，候选使用 Zev 公共 API。计时从创建内存输出和 writer 开始，经过每批压缩、`WriteBatch`、关闭 writer 和取得内存文件。有效位图和 definition levels 提前准备。批长为 257 或 4,096，前者覆盖非字节对齐的位偏移。 [写入器、计时和输入回执](archives.md) (`compress_bitmap_into/writer.tar.gz`)

| 输入 | P 核 | E 核 |
|---|---:|---:|
| Chicago DOUBLE，10,000 行 | 1.182–1.195× | 1.152–1.164× |
| 固定种子 INT32，80,000 行 | 1.210–1.268× | 1.203–1.218× |

表中使用 A/A 均值与 Zev 的配对中位数。Zev 在 288 个配对轮中均快于两条 A/A。预检比较了各批精确容量和额外容量下的值与未写入区域。每个输入和批长组合的三份 Parquet 文件逐字节相同，12 份文件均通过独立 Arrow-rs 解码并核对有效位及有效值的原始位模式。CPU 18 的 4,096 行 INT32 条件包含 A/A 离群值，原始样本及区间随归档保留。 [逐条件结果与验证](archives.md) (`compress_bitmap_into/writer.tar.gz`)

## 回归与复跑

共享位图校验的实验改变了已有展开内核的内联布局。相对 `76fed9c` 的展开对照为 0.921–1.025×，最慢分层是 CPU 8 上的 9,431 行独立输出。因此发布代码沿用原展开实现。32 位和 64 位展开探针分别与 `76fed9c` 共用机器码，最终压缩路径的 `.text` 和 `.rodata` 与压缩及写入计时对象各自一致。 [共享校验试验及指令回执](archives.md) (`compress_bitmap_into/bulk.tar.gz`)

x86-64-v3 ReleaseSafe 核心与内存门禁通过 76 项。定向 Debug 测试覆盖十种元素类型、全部位图字节、空位图、精确容量、原地写入和错误回滚。ReleaseFast 真机与 QEMU 8.2.2 均通过源、位图和目标的保护页测试。AArch64 和大端 PowerPC64 基线回退在 QEMU 上各通过八项位图测试。 [逐位与回滚测试](../../src/bitmap_compress_tests.zig) · [保护页](../../tests/guard_pages.zig)

```sh
repo="$PWD"
out="$(mktemp -d)"
tar -xzf "$repo/docs/evidence/compress_bitmap_into/bulk.tar.gz" -C "$out"
cd "$out"
sha256sum -c SHA256SUMS
python3 -B summarize.py measured-primary | diff - measured-primary/summary.txt
python3 -B summarize.py measured-reversed | diff - measured-reversed/summary.txt
bash build.sh "$repo" /path/to/pinned/highway /path/to/pyarrow/package
bash run.sh primary repeated
```

## 后续未准入的优化探索

- [位图零前缀](bitmap_zero_prefix.md) 与 [CSA 两轮实验](bitmap_csa.md)：保留正确性、实际对象和全部正负初筛结果，未替换生产计数算法。
- [充足容量单遍压缩](bitmap_population/single-pass-screening.md)：省去全窗预扫描的候选正确性通过，但公开压缩 503/720 个初筛单元小于持平，P 核 full 最差耗时增加约 151.6%；完整原始数据和局限归档，候选不准入。
- [精确输出循环简化](bitmap_population/exact-loop-screening.md)：可证明冗余的源量检查删除后实际减少 32 B、8 条指令，但唯一初筛无法建立稳定净收益；全部 51,840 原始行和正负结果归档，候选不准入。
- 这些探索产生的 [长位图与只读后缀测试](bitmap_validation.md) 已独立加入公共门禁；测试改进不表示算法更快。
