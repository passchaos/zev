# AVX2 筛选批处理与短尾

`filterInto` 在输入和容量都至少有 128 字节时，把首批的四个掩码合并检验。整批保留就写四个 32 字节块，整批丢弃就从下一批的绝对偏移继续扫描。同一批有混合结果时从第一个有命中的 32 字节块恢复筛选。零容量扫描直接定位第一个命中位置。

批处理后剩余 0–7 字节直接进入与短输入共享的处理。更长的余段从原始输入和输出上的绝对偏移恢复块循环，私有返回值在本次 Linux x86-64 LLVM 制品中通过寄存器传回消费和写入长度。

## 对标

i9-13900K，Zig 0.16.0 LLVM ReleaseFast x86-64-v3、GCC 13.3 和 Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`。候选、`8146f06` 的两个 A/A 标签、标量以及三个 Highway 入口在同一 ELF 中交错。逐条件以耗时中位数选最快的 Highway 入口。CPU 6 为每个条件启动 5 个进程各 28 轮，CPU 8 启动 3 个进程各 14 轮。矩阵包含冻结 Vort 输入、既有短尾和混合容量控制，以及 19 条批边界和容量用例。

| 条件 | 相对旧 Zev，两核范围 | 相对最快 GCC Highway，两核范围 |
|---|---:|---:|
| 128 字节全保留 | 1.263× | 1.105–1.106× |
| 129 字节全保留 | 1.683–1.722× | 1.100× |
| 130 和 135 字节全保留 | 1.440–1.461× | 1.045–1.175× |
| 257 和 513 字节全保留 | 1.249–1.421× | 1.025–1.101× |
| 129、135、255 字节全保留，容量不足 | 1.144–1.550× | 1.090–1.174× |
| 保留 128 字节、丢弃 128 字节后命中 | 1.475–1.492× | 1.189–1.195× |
| 冻结 Vort 输入和 27 KiB、13 MiB 重放 | 1.002–1.197× | 1.317–2.931× |

两核 GCC 矩阵共 117,208 条样本，两次构建的 `.text` 一致。每轮核对消费位置、写入长度、内容及哨兵。已独立复算输入摘要、样本顺序、分位数和配对统计。全矩阵 A/A 条件中位数范围为 0.982–1.057×，最大偏离在 CPU 8 的半数保留条件。 [CPU 6 汇总](byte_filter_batch_tail/cpu6-summary.json.gz) · [CPU 6 样本](byte_filter_batch_tail/cpu6-samples.ndjson.gz) · [CPU 8 汇总](byte_filter_batch_tail/cpu8-summary.json.gz) · [CPU 8 样本](byte_filter_batch_tail/cpu8-samples.ndjson.gz)

CPU 6 用 Clang 21 构建 Highway 的 23 条对照另有 13,524 条样本。128、129 字节全保留相对该对照分别是 0.954×、0.905×，相对同 ELF 里的旧 Zev 为 1.222×、1.429×。129 字节用例旧 Zev 6.149 ns，候选 4.298 ns。Clang 对照也领先部分受限容量和空批接单命中条件。 [Clang 汇总](byte_filter_batch_tail/clang6-summary.json.gz) · [Clang 样本](byte_filter_batch_tail/clang6-samples.ndjson.gz)

前 997 字节全丢弃且目标有容量的条件，改用绝对块偏移扫描后达到旧 Zev 的 0.986–0.987×。可写的 129 字节空批接单命中达到 GCC Highway 的 0.779–0.786×。零容量全丢弃的 2–3 字节控制比旧 Zev 慢约 8%，仍达到 GCC Highway 的 1.041–1.332×。CPU 8 的 16 字节前缀初测为旧 Zev 的 0.883×，同 ELF 在两核各启动 7 个进程复测均为 1.000×。 [16 字节复测](byte_filter_batch_tail/prefix16-recheck.json.gz)

GCC 制品中，批处理和短尾处于同一筛选入口，长余段通过绝对位置调用块循环。该调用从 `RAX/RDX` 接收两个计数。入口及其长路径的符号合计从 7,983 增至 8,458 字节。 [反汇编](byte_filter_batch_tail/filter.asm.gz)

## 正确性与复现

x86-64-v3 LLVM Debug 和 ReleaseSafe 的核心测试通过，本机与 QEMU 各通过六项保护页测试。AArch64 QEMU ReleaseSafe 通过四项保护页测试。批边界测试用输入与输出两侧贴页、从零到超额容量和八种保留分布，执行 2,688 组检查。Linux 工具链还成功编译 Windows COFF 与 macOS Mach-O 的 x86-64-v3 消费对象。 [测试日志](byte_filter_batch_tail/verify.log) · [对象格式](byte_filter_batch_tail/cross-build.txt)

在 Zev 根目录运行，输出目录需为新目录。追加 `--cxx clang++-21` 可构建第二种 Highway 对照，重复指定 `--case` 可筛选条件。

```sh
systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
  python3 -B tools/benchmark_byte_filter.py --vort ../vort --highway /path/to/highway \
  --zev-before 8146f06 --aa --short-capacities --batch-boundaries \
  --cpu 6 --rounds 28 --processes 5 --output /tmp/zev-filter-batch-tail-cpu6
systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
  python3 -B tools/benchmark_byte_filter.py --vort ../vort --highway /path/to/highway \
  --zev-before 8146f06 --aa --short-capacities --batch-boundaries \
  --cpu 8 --rounds 14 --processes 3 --output /tmp/zev-filter-batch-tail-cpu8
```
