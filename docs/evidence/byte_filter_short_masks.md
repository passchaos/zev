# AVX2 短字节筛选的重叠加载与掩码

`filterInto` 的 2–3 字节输入用两次 2 字节访问，4–7 字节用两次 4 字节访问，分别贴住输入首尾。每个谓词 lane 都来自输入。XMM 谓词生成位掩码后，排除首尾两次加载重复的字节。零容量用首个命中计算消费位置，单容量最多写一个字节并返回第二个命中的位置。多容量的混合输入共用现有八位排列索引表。计数只做一次，容量不足时直接从排列索引读出第一个放不下的命中，再写入精确前缀。

完整 8 字节块重复一次输入以执行 XMM 谓词，并保留低八位掩码用于压缩。ReleaseFast 的处理流程由实际计时符号和独立 8 lane 探针核对。`u8` 和 `i8` 共享精确读写规则，筛选顺序及 `consumed`、`written` 都按标量预期复验。

## 对标

i9-13900K，Zig 0.16.0 LLVM ReleaseFast x86-64-v3，GCC 13.3，Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`。候选、`9fbab60` 的两次旧实现调用、标量和三个 Highway 入口在同一 ELF 中轮转执行。每个条件按耗时中位数选最快的 Highway 入口。CPU 6 每个条件 5 个进程各 28 轮，CPU 8 每个条件 3 个进程各 14 轮。73 行包含冻结 Vort 十六进制语料与各长度控制组，还有命中靠后、两个命中相距较远及仅两个输出槽的短输入。

| 条件 | 相对旧 Zev，两核范围 | 相对最快 Highway，两核范围 |
|---|---:|---:|
| 4–7 字节，索引 0 和 2 命中、一个输出槽 | 1.086–1.528× | 0.868–1.133× |
| 4–7 字节，至少一个较晚命中、一个输出槽 | 1.670–2.599× | 1.347–1.457× |
| 4–7 字节混合，容量足够 | 1.302–1.358× | 1.126–1.183× |
| 5–7 字节混合，两个输出槽 | 1.385–1.409× | 1.017–1.041× |
| 8、9、15 字节 Vort 前缀 | 1.032–1.144× | 1.308–1.901× |
| 两个冻结 Vort 输入及 27 KiB、13 MiB 重放 | 1.008–1.071× | 1.658–2.662× |

各行取进程配对中位数的中位数。已复算 93,002 条记录的输入摘要、次序、消费和写入计数、耗时分位数与配对统计。原语逐轮比较完整输出和写入哨兵。两核制品的 `.text` 相同。A/A 的条件中位数覆盖 0.977–1.024×。 [CPU 6 汇总](byte_filter_short_masks/cpu6-summary.json.gz) · [CPU 6 样本](byte_filter_short_masks/cpu6-samples.ndjson.gz) · [CPU 8 汇总](byte_filter_short_masks/cpu8-summary.json.gz) · [CPU 8 样本](byte_filter_short_masks/cpu8-samples.ndjson.gz)

CPU 8 的 4 字节、一个输出槽原始行为 0.868× Highway。用 CPU 6 的同一个 ELF 对该输入在两核各额外运行 7 个进程、每进程 28 轮，CPU 6 和 CPU 8 分别达到 Highway 的 1.093× 和 1.077×，相对旧 Zev 为 1.525× 和 1.502×。原始计时和复跑结果同时留存。 [单行复跑](byte_filter_short_masks/four-byte-recheck.json.gz)

短混合 2 字节、33/65 字节前缀及 129 字节全保留仍有差距。129 字节全保留达到 Highway 的 0.743–0.750×，相对旧 Zev 为 1.022–1.045×。16 KiB 全丢弃且目标有容量的两行相对旧 Zev 为 0.976–0.977×，相对 Highway 为 1.133–1.136×。

计时符号的 2–3 和 4–7 字节入口用精确的 `VPINSRW`、`VPINSRD` 内存操作数拼接首尾；`VPMOVMSKB` 之前的字节重排省去。8 字节完整块生成一条精确内存源 `VPBROADCASTQ` 并直接提取掩码。计时入口及长路径合计由 7,254 增至 7,983 字节。 [实际反汇编](byte_filter_short_masks/filter.asm.gz)

## 正确性与复现

x86-64-v3 LLVM Debug 和 ReleaseSafe 通过核心筛选与压缩测试，在本机及 QEMU 各通过六项保护页测试。AArch64 QEMU ReleaseSafe 的四项筛选保护页测试通过。短输入检查穷举 0–7 字节、全部入选掩码、零到长度加一的容量，并覆盖 `u8/i8` 和输入输出分别贴页首、页尾的 16,384 个组合。 [测试记录](byte_filter_short_masks/verify.log)

从 Zev 根目录运行，输出目录需为新目录。

```sh
systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
  python3 -B tools/benchmark_byte_filter.py --vort ../vort --highway /path/to/highway \
  --zev-before 9fbab60 --aa --short-capacities --cpu 6 --rounds 28 --processes 5 \
  --output /tmp/zev-filter-masks-cpu6
systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
  python3 -B tools/benchmark_byte_filter.py --vort ../vort --highway /path/to/highway \
  --zev-before 9fbab60 --aa --short-capacities --cpu 8 --rounds 14 --processes 3 \
  --output /tmp/zev-filter-masks-cpu8
```
