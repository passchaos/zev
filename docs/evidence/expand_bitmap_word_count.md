# 整段位图校验的 64 位计数

混合位图的首末字节仍分别应用位偏移掩码。中间区域按 8 字节加载后计数。最后一次加载以中间区域结尾，可以与前一次重叠。右移剔除已计数的低字节，留下恰好一次计入的尾部。中间区域短于一个字时逐字节处理。所有加载落在已检查的位图窗口内。 [实现](../../src/bitmap_expand.zig)

## 四核整段展开

同一 x86-64-v3 ELF 比较 `bfb2d8b` 和候选的公开检查入口。Zig 0.16.0 ReleaseFast 为完整中间字生成 `POPCNTQ`。基线的两个标签指向同一函数，表中每轮以较短耗时为基准。四核各三进程、24 轮，所有确定填充的路径检查整段输出和两侧哨兵。Highway 与 Arrow C++ 使用与上轮相同的受信任输入适配器。 [源差异、机器码和计时](archives.md) (`expand_load/bitmap-word-population.tar.gz`)

| 原地输入 | 发布版 / 本版 | 最快 Highway / 本版 |
|---|---:|---:|
| 131,075 行、50% 随机 | 1.176–1.302× | 1.735–1.851× |
| 1,048,579 行、50% 随机 | 1.145–1.154× | 0.910–1.616× |
| 1,048,579 行、连续段 | 1.163–1.224× | 1.016–1.590× |
| Chicago 10,000 行 | 1.145–1.199× | 1.793–1.814× |
| cuDF Brotli 9,431 行 | 1.151–1.277× | 1.643–2.022× |

百万行连续段相对 Arrow C++ 为 0.995–1.038×。P 核最大的半密度随机输入相对 Highway 仍为 0.910–0.911×，分离缓冲区为 0.866–0.874×。 [分层结果及区间](archives.md) (`expand_load/bitmap-word-population.tar.gz`)

## 完整读取与链接顺序控制

Arrow-rs `52920f946` 在同一 ELF 切换已发布的 `bfb2d8b` 和本版。发布对象先链接时，全部 32 个读取消费条件均通过位图和有效值验证。80,000 行 PLAIN INT32 在 1,000 行批长为旧版的 1.000–1.019×，4,096 行批长为 1.009–1.033×。四个短 cuDF E 核优先条件分别以两种链接顺序复验。次序交换前为 0.976–0.987×，交换后为 1.021–1.028×，4,096 行批长的收益在两种顺序均存在。

另把两份完全相同的发布对象放在一个 ELF 的不同地址，原对象 `.text` 与只读表相同，链接后的指令差别仅在 PC 相对重定位。该控制的短 cuDF 在 E 核为 0.977–0.980×，同一地址的 A/A 接近持平。完整发布对象先链接时，短 cuDF E 核为 0.974–0.982×。这些结果保留了小批量读取对代码布局的敏感性。 [双顺序计时、同代码控制、指令与重定位](archives.md) (`expand_load/bitmap-word-reader.tar.gz`)

## 复跑

ReleaseSafe 的核心和内存门禁通过 71 项。保护页覆盖中间区域的重叠尾字、短输入和置位数不匹配时的原目标。Debug 定向用例、ReleaseFast 真机与 QEMU 保护页以及 AArch64 和大端 PowerPC64 的 QEMU 回退均通过。 [测试](../../src/bitmap_expand_tests.zig) · [保护页](../../tests/guard_pages.zig)

```sh
repo="$PWD"
out="$(mktemp -d)"
tar -xzf "$repo/docs/evidence/expand_load/bitmap-word-population.tar.gz" -C "$out"
cd "$out"
sha256sum -c SHA256SUMS
python3 -B summarize.py measured | diff - measured/summary.txt
bash prepare-fixtures.sh "$repo/docs/evidence/expand_load/bitmap-bulk.tar.gz"
bash build.sh "$repo" /path/to/pinned/highway /path/to/pyarrow/package
bash run.sh repeated
```
