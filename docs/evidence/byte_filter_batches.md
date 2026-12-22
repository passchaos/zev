# AVX2 字节筛选的批处理

对长度至少 128 字节的输入，`filterInto` 的 AVX2 路径以四个 32 lane 块为一批。全保留的前缀在输入和输出容量的交集内复制，每批合并四组掩码后判断一次。零容量或首块全丢弃且输出至少有一批空间时，合并掩码跳过连续全空批。零容量遇到首命中时直接返回输入位置。有输出容量时，从含命中的原 32 字节块恢复压缩。

长路径中，全保留块若只装得下部分字节，使用两个定宽首尾复制覆盖精确的输出前缀，然后返回下一输入位置。混合块的容量不足时沿用逐级缩宽。长路径独立编译，短输入使用原有块循环和精确余段。

## 对标和复现

Intel i9-13900K，Zig 0.16 LLVM ReleaseFast x86-64-v3，GCC 13.3，Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`。旧 Zev `9bd143c` 的两个标签与候选处于同一 ELF。Highway 的 16 lane、32 lane 和 32 lane scratch 对照都允许对全选块执行精确的部分复制。32 lane scratch 对照还使用匹配的 128 字节前缀批处理。逐形状选取耗时中位数最低的 Highway 入口。

24 个形状包含 Vort `e3146d052` 的固定 LZFSE 十六进制输入、缓存回放、短前缀和容量边界。CPU 6 每个形状启动 5 个进程，各交错 28 轮。CPU 8 用 3 个进程，各交错 14 轮。每次计时检查输出字节、`consumed`、`written` 和哨兵。

| 形状 | CPU 6 相对旧 Zev | CPU 8 相对旧 Zev | 相对最快 Highway，两核范围 |
|---|---:|---:|---:|
| 全保留，16 KiB | 1.514× | 1.491× | 0.967–0.983× |
| 全丢弃，零容量 | 1.211× | 1.214× | 1.154–1.161× |
| 全丢弃，16 KiB 容量 | 1.213× | 1.192× | 1.163–1.164× |
| 零容量，索引 1,023 首次命中 | 1.609× | 1.621× | 1.181× |
| Vort v1，127 B 容量 | 1.824× | 1.810× | 0.968–0.996× |
| Vort v2 空白筛选 | 1.132× | 1.112× | 1.472–1.543× |
| 混合保留约一半 | 1.101× | 1.101× | 4.898–4.919× |

两核全矩阵相对旧版的配对几何平均为 1.125× 和 1.120×。Vort v1 全容量为 0.952–0.964×，精确容量为 0.963–0.965×，7 字节前缀为 0.943–0.985×。CPU 8 的半数保留 A/A 为 1.051×，是两核最大的 A/A 偏离。复算了全部 30,576 条样本。 [CPU 6 汇总](byte_filter_batches/cpu6-summary.json.gz) · [CPU 6 原始样本](byte_filter_batches/cpu6-samples.ndjson.gz) · [CPU 8 汇总](byte_filter_batches/cpu8-summary.json.gz) · [CPU 8 原始样本](byte_filter_batches/cpu8-samples.ndjson.gz)

CPU 6 制品的旧函数为 1,723 字节。候选入口含短路径和分发，为 1,774 字节，长路径另占 3,360 字节。长路径的全保留批合并掩码后连续写四个 32 字节块，容量不足时直接使用定宽首尾写入。 [实际制品反汇编](byte_filter_batches/filter.asm.gz)

x86-64-v3 LLVM Debug 和 ReleaseSafe 在真机通过两项筛选核心测试和三项保护页测试，QEMU 各通过三项保护页测试。AArch64 ReleaseSafe 在 QEMU 通过三项保护页测试。新增测试对 127–257 字节的边界长度、输入输出两侧贴页、零与精确容量以及四种保留分布执行 576 组检查。

后续用等宽 Highway 对照复验 1–7 字节短尾。 [短尾证据](byte_filter_short.md)

从 Zev `9f108af` 的工作树根目录重跑。

```sh
systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
  python3 tools/benchmark_byte_filter.py --vort ../vort --highway /path/to/highway \
  --zev-before 9bd143c --aa --cpu 6 --rounds 28 --processes 5 --output /tmp/zev-filter-batches-cpu6
systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
  python3 tools/benchmark_byte_filter.py --vort ../vort --highway /path/to/highway \
  --zev-before 9bd143c --aa --cpu 8 --rounds 14 --processes 3 --output /tmp/zev-filter-batches-cpu8
```
