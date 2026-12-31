# AVX2 32 位精确前缀展开

8-lane 的 `expandLoad` 在 x86-64 LLVM AVX2 + POPCNT 目标上支持 `u32/i32/f32`。位置位图为空时直接返回填充值，满掩码读取整块。1–3 个有效值从前缀内部取三次标量读取。4–7 个有效值取各 16 字节的头尾窗口，两者均在前缀内。初版 `fa5a7a8` 用同一组符号扩展索引完成 `VPERMD` 和 `VBLENDVPS`，保留源和填充值的位模式。后续版本在首窗口预置填充值，使用一次重排完成展开。 [首窗口复用](expand_load_dword_fill.md) · [值测试](../../src/ops_tests.zig) · [保护页](../../tests/guard_pages.zig)

QEMU 8.2.2 在页末执行原型的 `VPMASKMOVD` 会触发访问异常。同一个受保护输入在 i9-13900K 上通过。本版使用精确宽度读，16 字节尾窗口在寄存器内拼接。公共入口的指令记录有两条 XMM 读取、一次寄存器拼接、一次有符号表扩展、一条重排和一条混合。 [最终 ELF 指令与回执](archives.md) (`expand_load/dword-avx2.tar.gz`)

## cuDF Parquet 的 INT32 日期列

从固定的 cuDF 示例原样提取 `date_col` 和 `date_col_2` 的物理 INT32 日期值及有效位图。每列 1,000 行、750 个有效值、五个 row group。列恢复计时每次传入八行的掩码和所需的密集前缀。两列分别有 108/125 和 120/125 个混合掩码块。独立 oracle 以 Unix epoch 整数日和 `0xa5a5a5a5` 空值生成逻辑输出。 [cuDF 固定输入](https://github.com/rapidsai/cudf/blob/d22b593fb2ad47c401d8bf99d1847703288e56e2/cpp/examples/parquet_inspect/example.parquet)

Zig 0.16.0 ReleaseFast 与 Clang 21 在同一 x86-64-v3 ELF 比较 `690dbf7` 和本版公共入口，以及 Highway 的 `LoadN + Expand` 和 `MaskedLoad + Expand`。两条 Highway 路径使用同一填充约定。`LoadExpand` 的 AVX2 实现会读取整个块。两核各 3 个进程，每进程 50 轮。每次计时结束都核对整列输出。两条 A/A 标签使用同一旧版函数。 [Highway 源码](https://github.com/google/highway/blob/cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66/hwy/ops/x86_256-inl.h#L9712)

| 列 | CPU | 旧 Zev / 本版 | Highway LoadN / 本版 | Highway MaskedLoad / 本版 |
|---|---:|---:|---:|---:|
| `date_col` | 6 | 2.088× | 1.567× | 1.009× |
| `date_col_2` | 6 | 2.031× | 1.711× | 0.993× |
| `date_col` | 8 | 2.301× | 1.250× | 1.015× |
| `date_col_2` | 8 | 2.175× | 1.239× | 1.011× |

五种合成密度相对旧版为 1.578–3.478×。相对 Highway MaskedLoad，CPU 6 的全空和 50% 密度分别为 0.833×、0.829×，CPU 8 为 0.978×、1.015×。该竞品路径在真机通过全部掩码和页边界正确性检查，在 QEMU 页末触发访问异常。本表衡量从已解码紧凑值恢复列的原语。 [配对区间及原始样本](archives.md) (`expand_load/dword-avx2.tar.gz`)

## Arrow-rs 完整 Parquet 读取

固定 Arrow-rs `52920f946`，比较同一 ELF 中原有标量逆序移动循环和调用 Zev 的逆序块写入。两条 A/A 标签指向同一个原有循环。三个入口共享准备、长度校验、resize 和每次填充一次的间接调用。Zev 桥接先验证有效位计数，再从末尾读取紧凑值并写回。批长 257 时，每个文件共进入填充 16 次，其中 8 次的起始偏移非零、6 次的位图偏移未按字节对齐。完整读出的类型、有效位图和有效值均与独立 oracle 核对。 [Arrow-rs 固定源码](https://github.com/apache/arrow-rs/blob/52920f946cf8aa038d04fe432e77889f8253b7ce/parquet/src/arrow/record_reader/buffer.rs)

两核使用 64、257、1000 三种批长。计时前把文件读到内存并缓存元数据。每个条件测 18 轮，每轮每臂重新创建读取器并解码到结束，重复 1,000 次。下表每行按同轮更快的 A/A 参考耗时除以候选耗时，取配对中位数。

| 输入 | 六个批长与 CPU 条件 | 257 行，CPU 6 / 8 |
|---|---:|---:|
| cuDF SNAPPY 字典编码 Date32 | 1.036–1.073× | 1.056 / 1.054× |
| 同一份数据的未压缩 PLAIN INT32 | 1.049–1.101× | 1.068 / 1.068× |

另按 CPU 8、6 和 PLAIN、cuDF 的顺序复测 257 行批长，各 24 轮。相对同轮较快 A/A，cuDF 为 1.048× 和 1.056×，PLAIN 均为 1.067×。两种编码使用相同逻辑日期和有效位图。首轮 12 条 A/A 行的中位数为 0.998–1.004×，单轮出现离群值，原始结果随包保存。该比较覆盖内存内的完整读取、解码和释放。 [Arrow 输入、源码差异与采样](archives.md) (`expand_load/dword-arrow.tar.gz`) · [反序复测](archives.md) (`expand_load/dword-arrow-rerun.tar.gz`)

独立留出采用 Arrow-rs 固定的 Apache Parquet 测试文件 `int32_with_null_pages.parquet`。该列 1,000 行，275 个空值，125 个八行块中有 24 个全空、45 个全满、56 个混合掩码。保持同一桥接对象、两核和三种批长，每个条件测 24 轮并核对有效位图和全部有效值。完整读取相对同轮较快 A/A 的配对中位数为 1.036–1.091×，其中 257 行在 CPU 6 和 8 为 1.074× 和 1.073×。 [Apache 固定输入](https://github.com/apache/parquet-testing/blob/ffdcbb5e22828186c7461e56dbd26a0fe3caee56/data/int32_with_null_pages.parquet) · [留出复跑与原始样本](archives.md) (`expand_load/dword-arrow-null-pages.tar.gz`)

## 验证与复跑

ReleaseSafe 的 `test-core test-memory` 共 65 项通过。定向值测试对三种 32 位类型遍历全部 256 个掩码，检查包括负零和带负载 NaN 的原始位。x86-64-v3 Debug 和 ReleaseFast 的值测试在真机通过，定向保护页在真机和 QEMU 通过。基线 x86 真机与基线 AArch64 QEMU 的 ReleaseSafe 回退通过定向值测试。公开 `f32` 消费对象完成 x86-64-v3 Windows 和 macOS 交叉编译。

```sh
repo="$PWD"
out="$(mktemp -d)"
tar -xzf "$repo/docs/evidence/expand_load/dword-avx2.tar.gz" -C "$out"
cd "$out"
sha256sum -c SHA256SUMS
python3 -B summarize.py measured | diff - measured/summary.txt
python3 -B extract.py --source fixtures/sources/cudf-example.parquet --output regenerated
for column in date_col date_col_2; do
    for blob in validity.bin dense.bin logical.bin; do
        cmp "fixtures/$column/$blob" "regenerated/$column/$blob"
    done
done
bash build.sh "$repo" /path/to/pinned/highway
bash run.sh fixtures repeated
```

提取器使用 PyArrow 20.0.0。重新构建时，`build.sh` 从本仓库恢复 `690dbf7`，应用归档的候选源码差异，并核对 Highway 提交。原始 ELF 摘要与目标指令分别存档。
