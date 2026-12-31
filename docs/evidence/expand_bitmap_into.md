# 整段位图展开

后续的 64 位置位校验与新的四核对照见 [整字计数和链接顺序复验](expand_bitmap_word_count.md)。

`expandBitmapInto(T, src, bitmap, bit_offset, dst, fill)` 读取从 `bit_offset` 开始的 `dst.len` 个低位优先的位。置位位置按顺序接收紧凑输入，未置位写入 `fill`。十种 Block 元素类型保留源及填充值的位模式。使用的位图字节与目标不相交，源可以是目标的精确前缀，也可以独立存放。函数在写入前验证位图范围、置位数和重叠，空源和空目标可在任意偏移成功。 [公开导出](../../src/root.zig) · [实现](../../src/bitmap_expand.zig)

倒序处理时，每个块写入前，未消费的密集值数等于剩余范围的有效位数，最多等于剩余逻辑长度。32 位 AVX2 + POPCNT 路径在有 32 个密集元素可读时，按四块处理一个位图字。每个 8 元素读取窗口到密集游标为止，位于完整紧凑输入内。后缀 rank 表选择当前块的值并填充空位，密集游标按该块的置位数递减。较短前缀复用 `Block.expandLoad` 或逐元素路径。连续的全空或全满字节达到 96 行时合并为一次填充或重叠安全复制，短组采用固定 32 行读写。 [倒序循环](../../src/bitmap_expand.zig) · [后缀 rank 表](../../src/ops/expand_x86.zig)

## 原地与独立缓冲区

同一 x86-64-v3 ELF 比较最终公开入口、首个四块原型，以及 `eaf2e78` 的逐块精确加载循环。两条 A/A 标签调用同一旧函数。Highway `cf2ce3b1` 比较 `LoadN + Expand`、`MaskedLoad + Expand` 和完整后缀窗口加 `TableLookupLanes`，表中每轮取最快。Arrow C++ 20.0.0 原样运行 `SpacedExpand`，包括其内部初始化。Zev 执行范围、置位数与重叠检查，各对照适配器接收已知合法输入。空槽以零填充，Arrow C++ 按其公开行为检查有效值与次序。 [对照构建与原始采样](archives.md) (`expand_load/bitmap-bulk.tar.gz`)

四核各 3 个进程、24 轮。计时前恢复初始缓冲，计时后逐项核对输出及两端哨兵。CPU 6/8 为 P 核，18/20 为 E 核。下表是原地模式在四核的配对中位数范围。

| 输入 | 逐块 Zev / 本版 | 最快 Highway / 本版 | Arrow C++ / 本版 |
|---|---:|---:|---:|
| 131,075 行，50% 随机 | 2.974–4.006× | 1.406–1.491× | 13.711–18.101× |
| 1,048,579 行，50% 随机 | 2.363–2.892× | 0.792–1.391× | 10.244–12.560× |
| 1,048,579 行，4,096 行连续段 | 0.870–1.389× | 0.871–1.297× | 0.843–0.846× |
| Chicago 出租车，10,000 行 | 1.191–1.350× | 1.484–1.532× | 10.732–10.950× |
| cuDF Brotli，9,431 行 | 0.910–0.968× | 1.285–1.697× | 2.294–3.181× |

相对首个四块原型，百万行连续段在 P 核为 1.528–1.530×，E 核为 0.993–0.994×。百万行随机用例在 P 核仍由 Highway 的最快对照领先。cuDF Brotli 的独立缓冲区在 P 核相对 Highway 为 0.803–0.811×。全满原地条件中，受信任的 Highway 适配器可直接返回，Zev 会核对全部位图。11 种输入均保留原地和可适用的独立缓冲区结果。 [分层统计和区间](archives.md) (`expand_load/bitmap-bulk.tar.gz`)

Chicago 位图来自 cuDF 固定测试数据，5,027 个空值。源列中所有有效 DOUBLE 都是整数，减去 17,000,000,000 后无损表示为有符号 INT32。Brotli 列的物理类型是 INT32、逻辑类型是 INT16，有 521 个空值，恢复输入按有符号 INT32 保存。两份原始数据、提取脚本、位图和逐位预期都在归档中。 [Chicago 数据](https://github.com/rapidsai/cudf/blob/d22b593fb2ad47c401d8bf99d1847703288e56e2/python/cudf/cudf/tests/data/parquet/replace_multiple_rows.parquet) · [Brotli 数据](https://github.com/rapidsai/cudf/blob/d22b593fb2ad47c401d8bf99d1847703288e56e2/python/cudf/cudf/tests/data/parquet/brotli_int16.parquet)

## 完整 Arrow-rs 读取

固定 Arrow-rs `52920f946`。同一 ELF 在生产读取器填充点切换 `6d22837` 的逐块桥接和最终公开 API。两条 A/A 标签共用旧对象，三臂使用同样的读取器和 resize。测试沿用 cuDF 日期、同数据的 PLAIN 转写及独立 Apache 空页文件，另增加固定种子的 80,000 行 PLAIN INT32 文件。大文件有 59,967 个有效值和 16 个 row group，验证同时覆盖非零读偏移和非字节对齐位图。所有 32 个计时条件均验过字段类型、行数、位图和有效值。 [读取器、固定输入生成器和原始结果](archives.md) (`expand_load/bitmap-bulk-reader.tar.gz`)

| 输入及批长 | 相对同轮旧版均值，四核 |
|---|---:|
| 80,000 行 PLAIN，批长 1,000 | 1.022–1.073× |
| 80,000 行 PLAIN，批长 4,096 | 1.062–1.079× |
| cuDF 日期，批长 257 或 1,000 | 0.993–1.012× |
| 1,000 行 PLAIN，批长 257 或 1,000 | 0.994–1.009× |
| 独立空页，批长 257 或 1,000 | 1.003–1.010× |

大文件的 144 个配对轮次中，最终实现有 143 轮同时快于两条旧版标签。四核的 cuDF 257 行批长均约慢 0.3%–0.7%。首个按块实现的 80,000 行结果为 1.063–1.125×，最终实现的取舍包含了长连续段处理，以上数字绑定最终对象。 [最终对照回执](archives.md) (`expand_load/bitmap-bulk-reader.tar.gz`)

## 复跑

x86-64-v3 ReleaseSafe 的 `test-core test-memory` 通过 71 项。Zig 定向测试覆盖 256 个掩码、十种元素类型、原地与独立缓冲区、错误回滚和 comptime。Debug、基线 x86 以及 QEMU AArch64 基线通过相同定向检查。ReleaseFast 保护页在真机和 QEMU 核对输入、位图、目标两端，覆盖混合位图、长连续段与不可读的零长度源。既有位图 `Block.expand` 和 `Block.expandLoad` 探针前后各自链接为同一函数。 [值测试](../../src/bitmap_expand_tests.zig) · [保护页](../../tests/guard_pages.zig)

```sh
repo="$PWD"
out="$(mktemp -d)"
tar -xzf "$repo/docs/evidence/expand_load/bitmap-bulk.tar.gz" -C "$out"
cd "$out"
sha256sum -c SHA256SUMS
python3 -B summarize.py measured | diff - measured/summary.txt
python3 -B fixtures.py parquet-sources regenerated
diff -r fixtures regenerated
bash build.sh "$repo" /path/to/pinned/highway /path/to/pyarrow/package
bash run.sh repeated
```
