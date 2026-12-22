# AVX2 的 16 像素 RGB8 解交错

Zev 在 LLVM AVX2 目标上为 16-lane 的 `u8/i8` 使用三个 XMM 读取覆盖恰好 48 个字节。每个 16 字节片段用同一个逆排列洗牌，随后用两条 `VPBLENDW`、两条 `VPBLENDVB` 和两条 `VPALIGNR` 组合出三个颜色平面。`Block.loadInterleaved(3)` 和带帧偏移的 `Full.loadInterleaved(3)` 共用这个实现。

## 原语对照

i9-13900K，Zig 0.16 LLVM ReleaseFast、Clang 21，均为 x86-64-v3。每次构建把候选、`d89c484` 的两个 A/A 标签和 Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66` 的 128 位 `LoadInterleaved3` 放在同一个 ELF 内。两个构建的 `.text` 与 `.rodata` 逐字节相同。四臂共用标量行尾。输入与三个输出平面均测量 64 字节对齐和偏移一字节。每个计时样本核对了三个完整输出平面、源数据与哨兵。

| 长度 | 相对旧 Zev，两核范围 | 相对 Highway，两核范围 |
|---|---:|---:|
| 16–17 像素 | 2.122–3.422× | 1.082–1.175× |
| 640–3840 像素 | 4.482–5.666× | 1.155–1.224× |
| 16,384–1,048,576 像素 | 2.545–4.002× | 0.934–1.018× |

20 个形状在 CPU 6 上各跑 5 个进程、每进程 24 轮，在 CPU 8 上各跑 3 个进程、每进程 16 轮。表中范围汇总各核各形状合并进程后的配对中位数。已独立复算 13,440 个样本的模式顺序、输出摘要、对齐及配对比值。A/A 的形状中位数范围是 0.996–1.005×。大工作集的最慢 Highway 对照来自 CPU 6 的 65,536 像素偏移一字节用例。 [CPU 6 汇总](rgb_load_xmm/cpu6-summary.json.gz) · [CPU 6 样本](rgb_load_xmm/cpu6-samples.ndjson.gz) · [CPU 8 汇总](rgb_load_xmm/cpu8-summary.json.gz) · [CPU 8 样本](rgb_load_xmm/cpu8-samples.ndjson.gz)

汇总的 `zev_head` 记录实验开始时的工作树基线，`source_sha256` 固定参与构建的候选源码。

计时入口从 570 字节降至 195 字节，内层三次 16 字节非对齐加载的位移为 0、16、32。Highway 内层同样进行三次 16 字节加载，使用九条 `VPSHUFB` 和六条 `VPXOR`。用同一探针分别编译 `d89c484` 和本次候选的 32 字节 RGB8/RGB16 读取，`.text` 和 32 字节常量段逐字节相同。 [实际计时反汇编](rgb_load_xmm/load.asm.gz) · [宽向量探针](rgb_load_xmm/wide.zig) · [宽向量校验](rgb_load_xmm/wide-check.txt)

LLVM x86-64-v3 Debug 和 ReleaseSafe、x86-64-v2 ReleaseSafe、AArch64 QEMU ReleaseSafe 的布局测试通过。保护页测试覆盖有符号与无符号字节、帧偏移 0 和 1，以及输入贴页首和页尾。AArch64 目标的编译期读取走可求值的 Zig 路径，运行期继续使用 NEON 结构加载。

## 隔离 imx JPEG 消费

固定 imx 为 `b309b223f662b1f457efdaa668dbc69ecb402098`。同一 ELF 的旧臂使用 imx 原有 RGB `@shuffle`，候选调用 Zev 的 `Block(u8, .{ .fixed = 16 }).loadInterleaved(3)`。两臂共用颜色系数、整数舍入、行尾与编码器。ReleaseSafe 下，`cat` 的三种采样各命中 4,800 次，`portrait_2` 的 4:4:4、4:2:2、4:2:0 分别命中 1,064、1,064、1,120 次。4:4:4 命中 YCbCr 转换，4:2:2 与 4:2:0 命中亮度转换。六对 JPEG 文件逐字节相同。 [命中计数与输出摘要](rgb_load_xmm/jpeg-audit.ndjson)

ReleaseFast 的路径计数在编译时移除。行转换使用真实 imx 内核，对照标量输出。整次编码测量质量 75 的公开 `encodeWithQualityAndSubsampling` 调用，输入解码、散列和读写文件在计时窗口之外。CPU 6 和 CPU 8 使用同一个 ELF。每个核心测试六个行转换条件和六个完整编码条件，每个条件 30 轮，每轮轮转两个旧臂和一个候选臂的位置。已独立复算 2,160 次计时和 144 次热身的输出摘要、顺序与统计。 [两核 95% 配对区间](rgb_load_xmm/jpeg-comparison.json) · [CPU 6 原始样本](rgb_load_xmm/jpeg-cpu6-samples.ndjson.gz) · [CPU 8 原始样本](rgb_load_xmm/jpeg-cpu8-samples.ndjson.gz) · [行转换反汇编](rgb_load_xmm/jpeg-row.asm.gz)

| 测量窗口 | CPU 6 配对比 | CPU 8 配对比 |
|---|---:|---:|
| 亮度行，113–4032 像素 | 0.992–0.994× | 0.936–0.976× |
| YCbCr 行，113–4032 像素 | 1.005–1.087× | 0.988–0.995× |
| 完整编码，六个条件的几何平均 | 0.993866× | 0.997979× |

CPU 6 的 `portrait_2` 4:2:2 为 0.977330×，95% 区间 0.962455–0.996495。其余 11 个完整编码区间跨过持平。CPU 8 的 `cat` 4:4:4 A/A 中位数为 1.025128×，其余完整编码 A/A 中位数在 0.986–1.018×。显著的行转换收益出现在 CPU 6 的 YCbCr 较长行，亮度行存在退化。imx 实验保留为隔离补丁。

## 重跑

用 Zig 0.16 和固定 Highway 提交，从 Zev 根目录运行。输出目录需为新目录。

```sh
systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
  python3 -B tools/benchmark_rgb_load.py --highway /path/to/highway --cxx clang++-21 \
  --cpu 6 --rounds 24 --processes 5 --vector-bytes 16 --output /tmp/zev-rgb-xmm-cpu6
systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
  python3 -B tools/benchmark_rgb_load.py --highway /path/to/highway --cxx clang++-21 \
  --cpu 8 --rounds 16 --processes 3 --vector-bytes 16 --output /tmp/zev-rgb-xmm-cpu8
```

在同一父目录准备本次 Zev 工作树（命名为 `zev`）、固定 imx 工作树（命名为 `imx`）及 [依赖清单](rgb_load_xmm/frozen-dependencies.txt) 中列出的仓库。把 [构建脚本](rgb_load_xmm/build-consumer.sh)、[正确性审计脚本](rgb_load_xmm/verify-encode.sh)、[计时脚本](rgb_load_xmm/measure-consumer.py)、依赖清单、[补丁](rgb_load_xmm/imx.patch.gz) 与 [图片校验清单](rgb_load_xmm/fixtures.sha256) 放到该父目录。在其 `fixtures/` 中放入 image-rs/image `86e7792285a05049e43f68a7fd55de66ca88e5ab` 的 `tests/images/jpg/progressive/cat.jpg` 与 `tests/images/jpg/portrait_2.jpg`。从该父目录运行下面的命令。

```sh
gzip -dc imx.patch.gz | git -C imx apply -
./build-consumer.sh ReleaseSafe
./verify-encode.sh
./build-consumer.sh ReleaseFast
for cpu in 6 8; do
  systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
    ./measure-consumer.py --exe out/ReleaseFast-x86_64_v3/bin/jpeg-rgb-consumer \
    --cpu "$cpu" --pairs 30 --output "paired-cpu$cpu"
done
```
