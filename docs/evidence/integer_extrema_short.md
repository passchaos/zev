# x86 短整数切片极值

LLVM x86-64 SSE4.1 路径对不足 128 位且至少四个元素的有符号和无符号字节、半字切片，使用首尾各一次的 32 位或 64 位读取消除逐元素循环。读取可重叠并始终落在切片内。字节扩宽为 16 位供水平归约使用。可由两个 128 位向量覆盖的切片复用首尾向量，原生宽度的短切片共用长路径的水平归约出口。

## 配对结果

候选的计时源码为 Zev `fed99fd`。Intel i9-13900K，Zig 0.16 LLVM ReleaseFast x86-64-v3，GCC 13.3 和 Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`。每核的候选、旧 Zev `62f7409` 的两个 A/A 标签及其他对照位于同一 ELF。旧版与候选入口均按 64 字节对齐。三种元素类型各测 42 个长度，CPU 6 每个长度用 5 个进程各交错 28 轮，CPU 8 用 3 个进程各交错 14 轮。160,524 个读数的原始极值、顺序和配对统计均已复算。

Highway 使用 1、2 和 4 组累加器。双累加器版本增加了与 Zev 同样宽度的 32 位及 64 位首尾精确读取，用于小于 128 位的字节和半字输入。逐长度按耗时中位数选择最快对照。表中为跨两核测量的配对比范围。

| 输入 | 相对旧 Zev | 相对最快 Highway |
|---|---:|---:|
| `u8`，4–7 元素 | 1.787–2.451× | 0.889–0.892× |
| `u8`，8–15 元素 | 2.336–3.799× | 0.735–0.778× |
| `u8`，16–31 元素 | 1.285–1.286× | 1.894–1.997× |
| `u16`，4–7 元素 | 1.578–2.428× | 0.856–0.857× |
| `u16`，8–15 元素 | 1.166–1.167× | 1.831–2.000× |

相对旧 Zev，`u8` 2 元素为 0.933–0.948×，`u16` 1 元素为 0.876–0.886×，16 元素为 0.889×，4,096 元素为 0.963–0.971×。测得的 `u8` 32–65,536 元素为 0.986–1.380×，`i32` 对照整体几何平均在 1.001× 内。CPU 6 的 A/A 中位数范围为 0.976–1.014×，CPU 8 最低为 `u16` 512 元素的 0.924×。 [CPU 6 汇总](integer_extrema_short/cpu6-summary.json.gz) · [CPU 6 原始样本](integer_extrema_short/cpu6-samples.ndjson.gz) · [CPU 8 汇总](integer_extrema_short/cpu8-summary.json.gz) · [CPU 8 原始样本](integer_extrema_short/cpu8-samples.ndjson.gz)

后续把 16 个半字转到两次 XMM 加载，并复测了原语及实际 AVIF 消费。 [16 元素边界证据](integer_extrema_16.md)

x86-64-v2 LLVM Debug、x86-64-v3 LLVM ReleaseSafe 和基线 x86-64 LLVM ReleaseSafe 各通过八种整数类型的极值与 2,096 组页边界检查。AArch64 和 RISC-V 64 的 ReleaseSafe 极值测试在 QEMU 下通过。x86-64-v3 计时制品的短路径生成 `VPHMINPOSUW`。 [反汇编](integer_extrema_short/extrema.asm.gz)

与 `de8abfa` 合并后，ReleaseSafe 的极值、保护页和 Q15 专项通过。重编的三个计时入口与原制品的归一化指令一致。

从 Zev 仓库根目录执行，以指定 Git 快照建立同 ELF 的旧版对照。

```sh
systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
  python3 tools/benchmark_minmax.py --highway /path/to/highway --baseline-ref 62f7409 \
  --cpu 6 --rounds 28 --processes 5 --output /tmp/zev-extrema-short-cpu6
systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
  python3 tools/benchmark_minmax.py --highway /path/to/highway --baseline-ref 62f7409 \
  --cpu 8 --rounds 14 --processes 3 --output /tmp/zev-extrema-short-cpu8
```
