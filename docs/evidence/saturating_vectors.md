# u8/u16 无符号饱和 SIMD 归约

基线为 `bd0447eda27cca9b91c1669c48557422d93fc100`（实现与 `b9dcc96` 相同）。本轮采用运行时、同类型 `u8→u8` / `u16→u16`、至少一个 native vector 的 `.saturating` SIMD 归约。24 个正式进程显示所有被测 SIMD 长度均有收益，但部分短输入变慢；这是以长输入吞吐提升换取小输入额外开销的取舍，不是全长度无回退，也不是已全面超越 Highway。

## 算法及边界

四路向量饱和累加，合并后处理剩余完整向量，再宽化到 `u32` 做水平归约；不足一个向量的标量尾部也加到 `u32`，最后统一 clamp。没有额外尾读，没有 padding 要求，也没有饱和提前退出。实现放在 `src/reduce/saturating.zig`，分派留在 `src/reduce.zig`。

对非负输入，`a ⊕ b = min(M, a+b)` 满足结合律、交换律。若每 lane 均未饱和，宽化后的和为真实总和；若任一 lane 已饱和，宽化和至少为 M，最后 clamp 仍然正确。向量宽度至多 512 bits，合并向量及尾部至多 `2*N-1` 项：u8 至多 `127*255`，u16 至多 `63*65535`，都能放进 u32；实现有编译期断言。窄向量直接 `@reduce(.Add)` 是错误的，因为整数 reduce 是 wrapping 而不是 saturating。

短输入保留原路径，comptime 保留原实现。跨类型输入仍逐项 `@intCast`，即使累加已饱和也不能绕过非法转换。signed saturation、checked 溢出、浮点严格配对顺序及 wrapping 路径不变。

## 可复核验证

新增测试同时检查 ordered/tree 两个 API：u8/u16、0…257 和幂边界至 4097、八种起点偏移；包括稀疏不饱和输入、全局和 max−1/max+1、逐位置单非零扫描。独立 scratch tree oracle 不共享 SIMD 实现。保护页增加 u16 饱和及 ordered API，防止正确结果掩盖越界访问。

最终源码在隔离树中执行，未混入并发位图修改：

| 门禁 | 结果 |
|---|---:|
| ReleaseSafe / x86-64-v3 核心 | **73/73** |
| Debug / baseline、ReleaseFast / v3 sums | 各 **10/10** |
| AArch64、PowerPC64 大端 QEMU / ReleaseSafe sums | 各 **10/10** |
| Debug / baseline、ReleaseSafe / v3、ReleaseFast / v3 归约保护页 | 各 **4/4** |
| 编译期拒绝契约 | **25/25 steps** |
| WASI SIMD128 / ReleaseSafe sums | 编译通过，未运行 |

对 `widetail` 的两种错误变异均先编译成功再执行：只保留下半向量的变异在新增测试中实际失败（`u8→u8 length=32: expected 254, found 127`，退出 1）；额外一次 volatile 尾读在 ReleaseFast 保护页实际触发 SIGSEGV（退出 −11）。对应未变异版本分别通过。原样复用前轮跨类型 fixture，确认饱和前缀之后的 signed −1、signed 32767、unsigned 256 均仍触发预期 `@intCast` panic，合法值返回 255。变异版与最终版仅增加的注释和编译期断言有区别，其未变异 baseline 的 ReleaseFast/v3 `.text` 与最终版逐字节一致。

初筛候选的测试不能替代最终源码的门禁；错误变异仅证明这些测试能识别所注入的错误，不是全部可能错误的证明。本轮没有 512-bit native 的运行时证据，也未新增长 u16→u16 的专门 comptime fixture；这些范围不冒充已运行验证。

## 性能对照范围

固定真实 Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`，比较饱和向量累加的 1/2/4 路，以及宽化分组和的 1/4 路。u8 使用 `SumsOf8`，u16 饱和方案末尾使用 `SumsOf2`，宽化方案使用 `SumsOf4`。宽化对手的普通 u64 和只在本基准 `n<=65537` 下证明不会溢出，不冒充任意长度的公共算法。

每种整数类型只有一个 noinline/opaque 间接调用计时循环，八个 slot 包含旧版 A/A、新版和五个 Highway 对手。计时包括相同的结果 checksum 累加开销，不能与此前使用不同循环的绝对 ns 直接比较。十六轮轮换/逆序使每个 slot 在每个位置出现两次。三种计时输入为 zero、sparse1（最大总和 65，始终不饱和）、fullrandom；每进程先执行 90,880 次独立标量 oracle 比较，计时结果也校验 checksum。

正式复验使用 Clang/GCC、P4/E24、primary/reversed 链接布局和多个独立进程，编译前冻结源码，每个编译器配置完成其全部构建后再串行计时；下一个编译器配置在前一配置的计时结束后构建。共享主机并未独占，未持续审计其他会话的进程；串行与无构建重叠只保证本会话已知任务。归档 `STATUS.md` 中更强的“没有无关构建重叠”措辞没有完整主机监测证据，不能当作已验证事实。每轮比值 `min(old,A/A)/new` 及 `min(五个 Highway)/new`，先取进程内中位数，再取进程间中位数。后者保守偏向对手，并不是一个实际 dispatcher。范围不是置信区间。

所有被比较实现均完整扫描输入；对于同类型无符号饱和，数据相关的提前退出也可能是合法且更快的算法，本轮没有测量它，因此不能声称已超越所有饱和归约算法或业界最佳实现。

## 候选选择

初筛保留三种源码和全部数据：原始 SIMD（逐项饱和尾部）、`widetail`（本轮采用，宽化尾部）、`wideall`（也将短输入送入宽化内核）。`wideall` 未显示足够稳定的短输入收益，故不扩大分派范围。初筛使用 P6/E18，不混入正式复验矩阵。

## 正式结果及采用取舍

Clang 21.1.8 / GCC 13.3，P4/E24，每编译器 12 个进程（两布局 × 两核心 × 三进程），每条件十六轮；共 24 个进程、2,496 个独立汇总条件。所有进程完成正确性与计时 checksum 检查。每组下面的几何均值包含两布局及三种输入，不作为全部工作负载的加权收益：

| 编译器 / 核心 | 类型 | 1,023–8,193 项：旧版 / 新版范围 | 相对最快 Highway 几何均值 |
|---|---|---:|---:|
| Clang / P4 | u8 | 16.89–31.56× | 0.940× |
| Clang / P4 | u16 | 8.51–16.09× | 0.942× |
| Clang / E24 | u8 | 11.59–28.20× | 1.000× |
| Clang / E24 | u16 | 6.97–14.02× | 0.994× |
| GCC / P4 | u8 | 15.71–31.78× | 1.026× |
| GCC / P4 | u16 | 8.58–16.49× | 1.021× |
| GCC / E24 | u8 | 12.35–28.54× | 1.089× |
| GCC / E24 | u16 | 7.36–14.36× | 1.084× |

65,535–65,537 项相对最快 Highway 的几何均值：GCC/P 为 u8 **1.215×**、u16 **1.210×**；Clang/P 约 **0.992–0.993×**；Clang/E 约 **0.920–0.928×**。因此编译器与核心的负结果不能省略。

对本轮所有被测 SIMD 长度（u8 ≥32，u16 ≥16），相对旧版最小收益分别为 **1.511×**、**1.057×**。短输入未进入 SIMD，但新增分派及代码布局/代码生成变化仍可能影响耗时；不能把“保留标量路径”写成“性能不变”。Clang/P 的 u16 4–15 项几何比值约 **0.854×**，最差 reversed/zero/15 从旧版到新版增加 **1.627 ns**（比值 **0.740×**）；GCC 最差短输入绝对增加 **1.269 ns**（primary/P/u8/sparse1/15）。全部逐进程短输入中位数保留在 `short-processes.csv`。

本轮采用的理由是所有被测 SIMD 长度均改善、长输入有数量级的吞吐提升，同时局部短输入开销明确、未改变语义；后续优化仍需处理这些开销。此前被拒绝的 wrapping 尾部候选只有有限局部收益且长输入也退化，不能用本轮结论替它们背书。A/A 比值 Clang 约 0.983–1.006，GCC 约 0.962–1.038；A/A 接近一仍不能证明不存在共享慢状态，不推断未经硬件计数器确认的原因。

后续[短输入分块实验](saturating_short_blocks.md)虽改善部分短输入，但 24 进程复验仍有向量边界及长输入回退，未采纳；本批实现保持不变。

## 复现与归档

[源码快照、24 个正式进程、全部初筛及验证证据](archives.md) (`saturating_vectors/benchmark.tar.gz`)。完整命令与方法见 [`bench/saturating/README.md`](../../bench/saturating/README.md)。源码和对象身份在编译前冻结；正式树未包含并发位图改动。汇总工具普通 Python 与 `-O` 各 **30/30** 单测通过。

解包后在证据根目录运行：

```sh
sha256sum --quiet -c SHA256SUMS
python3 -B clang/candidate/bench/saturating/summarize.py clang/raw | diff - clang/summary.txt
python3 -B gcc/candidate/bench/saturating/summarize.py gcc/raw | diff - gcc/summary.txt
python3 -B analyze.py . | diff - analysis.txt
```

工具严格拒绝不完整的 CPU/layout/process/type/pattern/length/round 矩阵、重复或错序轮次、非法 order/iterations、非有限或非正耗时，以及源码、对象、ELF、命令和 raw CSV 的身份不符。保留整个证据目录才能复算；不要只拷贝 raw CSV。

测量结束后仅对 `bench/saturating/bridge.zig` 做 Zig 格式化；测量时快照保持原样，最终格式化版本另附 `validation/formatted-bridge.zig`。重编后它与两份正式 bridge 对象的整个 `.text` 均为 SHA256 `b4b6a537b56bde3f00684468aec44bf04d59298d7199d7a366391ce9b58ca8e5`，不是用格式化后的文件冒充原始源码哈希。
