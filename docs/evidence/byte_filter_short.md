# AVX2 字节筛选的短尾

4–7 字节用两次精确的 4 字节首尾加载覆盖。XMM 字节排列把真实输入按顺序放在低位，其余 lane 复制首字节。谓词只读取来自输入的值，`VPMOVMSKB` 提取结果。全保留直接复制精确前缀。混合掩码保留低位入选元素，容量不足时用第一个放不下的命中位置计算 `consumed`。

单字节从同一逐元素谓词直接得出消费和写入长度。少于四个字节的整段输入绕过块宽分发。整段输入不足八个字节且容量为一时，也在块宽分发之前用标量扫描，遇到第二个命中即停止。完整 8 lane 块的掩码扩展到 128 位后使用 `VPMOVMSKB`。

## 对标

i9-13900K，Zig 0.16 LLVM ReleaseFast x86-64-v3，GCC 13.3，Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`。旧版 `9f108af` 的两个 A/A 标签和候选位于同一 ELF。Highway 的 32 lane scratch 对照增加了等宽的首尾加载、字节排列、掩码提取和容量截断。逐形状以耗时中位数选择最快的 Highway 对照。

52 个形状覆盖逐长度的全保留、混合、全丢弃和有限容量短输入，并保留 Vort `e3146d052` 的冻结 LZFSE 十六进制筛选形状、整块和批处理对照。CPU 6 每个形状测 5 个进程，每进程交错 28 轮。CPU 8 每个形状测 3 个进程，每进程交错 14 轮。每轮核对输出、写入长度、消费位置和哨兵。

| 形状 | 相对旧 Zev，两核范围 | 相对最快 Highway，两核范围 |
|---|---:|---:|
| 1 字节全保留 | 1.390–1.446× | 1.089–1.091× |
| 4–7 字节全保留 | 1.265–1.753× | 0.959–1.171× |
| 7 字节全保留 | 1.750–1.753× | 1.141–1.164× |
| 4–7 字节混合 | 1.153–1.370× | 0.941–0.996× |
| 4–7 字节，容量为一的混合 | 1.094–1.136× | 0.792–0.825× |
| 4–7 字节全丢弃，零容量 | 1.376–1.529× | 1.090–1.122× |
| 15 字节 Vort 前缀 | 1.573–1.598× | 1.783–1.808× |
| 31 字节 Vort 前缀 | 1.399× | 1.595–1.597× |

完整 8、16、32 字节相对旧版的配对中位数分别为 1.115–1.119×、1.067–1.068× 和 1.019–1.051×。65 字节前缀为 0.936–0.969×。CPU 8 的半数保留和前缀后混合为 0.957× 和 0.959×。CPU 6 的 A/A 中位数为 0.986–1.011×。CPU 8 的全保留和单字节丢弃 A/A 分别为 0.894× 和 1.086×。全部 66,248 条原始样本已复算。 [CPU 6 汇总](byte_filter_short/cpu6-summary.json.gz) · [CPU 6 原始样本](byte_filter_short/cpu6-samples.ndjson.gz) · [CPU 8 汇总](byte_filter_short/cpu8-summary.json.gz) · [CPU 8 原始样本](byte_filter_short/cpu8-samples.ndjson.gz)

CPU 6 计时制品的筛选入口加长路径由 5,134 增至 7,254 字节。完整 8 lane 块的旧掩码经过扩宽、提取和打包，候选用 XMM 的 `VPMOVMSKB` 提取掩码。 [实际反汇编](byte_filter_short/filter.asm.gz)

x86-64-v3 LLVM Debug 和 ReleaseSafe 的核心筛选与压缩测试通过，原生及 QEMU 各通过六项保护页测试。AArch64 QEMU ReleaseSafe 通过四项筛选保护页测试。新增检查穷举 0–7 字节、每个保留掩码、从零到长度加一的容量、两侧保护页及 `u8`、`i8`，共 16,384 组。

计时候选源码为 Zev `cca7013`。与 `d49ce5d` 合并后，筛选、压缩、交错写入和保护页专项均通过，重编筛选入口和两份长路径的归一化指令均与计时制品一致。

## 重跑

从 Zev 仓库根目录执行，确保输出目录为新目录。

```sh
systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
  python3 tools/benchmark_byte_filter.py --vort ../vort --highway /path/to/highway \
  --zev-before 9f108af --aa --cpu 6 --rounds 28 --processes 5 --output /tmp/zev-filter-short-cpu6
systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
  python3 tools/benchmark_byte_filter.py --vort ../vort --highway /path/to/highway \
  --zev-before 9f108af --aa --cpu 8 --rounds 14 --processes 3 --output /tmp/zev-filter-short-cpu8
```
