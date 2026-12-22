# 16 个半字的整数极值归约

x86 上的 16 个半字占满一个 256 位向量。之前的路径加载该向量，再为两次水平归约各提取一次高半部。候选把这个长度交给已有的 128 位首尾加载路径，使用两次精确的 16 字节加载，在 XMM 内合并后归约。更长的输入继续按原生宽度处理。 [反汇编](integer_extrema_16/primitive/extrema.asm.gz)

## 原语对照

i9-13900K，Zig 0.16 LLVM ReleaseFast x86-64-v3。每核用同一 ELF 比较候选、两个指向 Zev `0fb2f04` 的 A/A 标签、标量和三种 Highway 变体。Highway `cf2ce3b1` 的双累加器对照也为恰好 16 个半字接入两次 XMM 加载和水平归约。每种类型测 42 个长度，每个长度启动 3 个进程各交错 14 轮。输入从 64 字节边界偏移一个元素。

| CPU | Zev `0fb2f04` | 候选 | 双 XMM Highway | 候选相对旧版的配对中位数 |
|---|---:|---:|---:|---:|
| 6 | 2.00468 ns | 1.40215 ns | 1.40359 ns | 1.42829× |
| 8 | 1.96522 ns | 1.37613 ns | 1.37592 ns | 1.42795× |

16 元素的所有进程中，候选相对旧版的 95% 配对区间均高于 1，相对双 XMM Highway 的区间均覆盖 1。其余长度的配对几何平均在两个核分别为 1.00056× 和 1.00038×。`u8` 256 元素在两核记录到 0.93666× 和 0.93846×，该类型的非空路径在两臂的归一化指令一致。保留全部对照。 [CPU 6 汇总](integer_extrema_16/primitive/cpu6-summary.json.gz) · [CPU 6 原始样本](integer_extrema_16/primitive/cpu6-samples.ndjson.gz) · [CPU 8 汇总](integer_extrema_16/primitive/cpu8-summary.json.gz) · [CPU 8 原始样本](integer_extrema_16/primitive/cpu8-samples.ndjson.gz)

两核逐一测量缓存行内 0–62 的 32 个偶数起始偏移，包含 15 个跨行位置。相对旧版的每偏移配对中位数为 1.318–1.440×，相对双 XMM Highway 为 0.924–1.006×。CPU 8 的最低 A/A 为 0.976×。全尺寸矩阵和对齐扫描共复算 92,904 个原语读数。 [CPU 6 对齐汇总](integer_extrema_16/primitive/cpu6-alignment.json.gz) · [CPU 6 对齐原始样本](integer_extrema_16/primitive/cpu6-alignment.ndjson.gz) · [CPU 8 对齐汇总](integer_extrema_16/primitive/cpu8-alignment.json.gz) · [CPU 8 对齐原始样本](integer_extrema_16/primitive/cpu8-alignment.ndjson.gz)

x86-64-v2 LLVM Debug、x86-64-v3 LLVM ReleaseSafe 和基线 x86-64 LLVM ReleaseSafe 的八种整数类型差分测试及 2,096 组页边界通过。AArch64 和 RISC-V 64 的 ReleaseSafe 极值测试在 QEMU 下通过。

## AVIF 消费

隔离的 imx/Meridian worker 在相同 ELF 中切换连续 16 个 `u16` 的预测极值，其余长度和 residual 归约使用同一 Zev。ReleaseSafe 的十张图在 `decodeInto` 与 owned API 下均核对了像素哈希、极值汇总、旧版调用数和 I420 选路。三个 `csp` 用例各有 12 次命中。ReleaseFast 在 CPU 8 对四张图各测 21 对 A/A 和 21 对 A/B，计时包括 `AvifDecoder.init` 和完整 `decodeInto`。

| 图像 | 每次 `decodeInto` 的 16 元素调用 | 完整解码 A/B | 95% 配对区间 |
|---|---:|---:|---:|
| Ducky | 1,664 | 1.003418× | 0.990147–1.034310 |
| Kodim03 | 2,930 | 0.995623× | 0.981768–1.024622 |
| Kodim23 | 1,634 | 1.025388× | 1.001906–1.040275 |
| Dog | 16 | 0.993820× | 0.981169–1.006789 |

A/B 几何平均为 1.004485×。A/A 中位数为 1.002055–1.008985×，Dog 的 A/A 区间为 1.002680–1.009923。仅 Kodim23 的 A/B 区间高于持平。复算了全部 168 对。分配指标和完整输出签名逐对一致，最大 A/B 峰值 RSS 比为 1.005827。 [选路审计](integer_extrema_16/avif/avif_audits.json.gz) · [整图汇总](integer_extrema_16/avif/avif_summary.json) · [原始配对](integer_extrema_16/avif/avif_samples.ndjson.gz) · [预测符号反汇编](integer_extrema_16/avif/prediction.asm.gz) · [构建与复现](integer_extrema_16/avif/REPRODUCE.md)

## 重跑原语

从 Zev 仓库根目录执行，确保输出目录为新目录。

```sh
for cpu in 6 8; do
  systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
    python3 tools/benchmark_minmax.py --highway /path/to/highway --baseline-ref 0fb2f04 \
    --cpu "$cpu" --rounds 14 --processes 3 --output "/tmp/zev-extrema16-$cpu"
  PYTHONPATH=tools python3 -B docs/evidence/integer_extrema_16/primitive/alignment.py \
    "/tmp/zev-extrema16-$cpu/extrema" "/tmp/zev-extrema16-alignment-$cpu" --cpu "$cpu"
done
```
