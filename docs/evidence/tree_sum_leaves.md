# 严格浮点树的固定叶节点

本批只改 `sumTree` 的私有浮点 helper：长度 4 和 8 直接写出原相邻配对树，减少递归调用。不改变空输入、单元素、奇数尾项、严格舍入、整数归约或公共签名。没有零填充、重叠尾读或 `@reduce(.Add)`；单项和奇数尾项仍原样传递。

```text
4: (a+b) + (c+d)
8: ((a+b)+(c+d)) + ((e+f)+(g+h))
```

源码保留普通标量表达式，由后端决定是否向量化。初筛分别比较了标量 4、显式 shuffle 向量 4、标量 4/8、显式 shuffle 向量 4/8，以及公共入口处理 2/3 的版本；初筛没有提供采用显式向量表达式的稳定优势证据，因此不增加向量 helper 或 ISA 分支。初筛的短输入数字后来发现受计时器循环布局偏差影响，不作为最终退化结论；候选源码和原始记录保留以便复查。

## 验证范围

- 定向 `sums` 测试以独立 scratch 数组逐轮配对为参考。新增元素偏移 0…7、长度 0…129 及长幂边界，有限值和正负零逐位对照；4/8 叶的每个位置注入 NaN、正负无穷，并穷举正负无穷相遇的位置。NaN 只比较类别，不承诺 payload；编译期补齐直接长度 4…9。
- 独立 `tests/reduce_guard_pages.zig` 在 Linux/macOS 建立两端不可访问的内存区域。f32/f64 各覆盖 0…129，以及 256…4096 的幂邻域；首端、仅元素对齐的偏移、无 padding 尾端和指向保护页的空切片，共 10,442 次逐位比较。新 `test-reduce-memory` 也纳入原 `test-memory`，不触碰并发修改的 bitmap 保护页测试。

验证结果：隔离掉并发 bitmap 改动的 ReleaseSafe 核心/内存门禁 **90/90**；定向 sums 的 baseline Debug 默认后端、Debug LLVM、ReleaseFast 与 v3 ReleaseSafe 各 **8/8**；AArch64 和大端 PowerPC64 QEMU 各 **8/8**。独立保护页在 baseline Debug 和 v3 ReleaseFast 各 **2/2**，ReleaseSafe 也已纳入 90 项门禁。Wasm32 WASI ReleaseSafe 仅编译通过，未计为目标运行。

变异验证另在隔离源码树运行独立保护页根，三组均先编译成功：对照组 **2/2**；把 4 项改为线性括号时，f32/f64 都在运行期逐位断言失败（7 与 7.25）；强制额外读取 `src.ptr[src.len]` 时，在尾保护页触发 SIGSEGV。Zig 崩溃处理器随后以 SIGABRT 结束，日志分别记录原始故障与最终信号，未把编译失败当成检错成功。

反汇编确认：标量 8 项表达式在 v3 LLVM 下自行生成 `VHADDPS/VHADDPD` 等相邻配对指令；baseline 对象未出现 AVX、LZCNT 或 SHLX，分割仍用 BSR。不要求特定机器指令才能保证数值顺序。审计仅限这些归约对象，不代替全程序 ISA 审计。

## 性能方法与边界

增量基线为 `067ad61b3ef60d61e8e6fc7b0e5d3d8a7ad32ca0`，**不是上一轮使用的 f5c24de**。旧、新实现编入同一 ELF；正常 C ABI wrapper，不强制归约函数 inline/noinline，无 LTO，输入长度在运行时传入。独立逐轮参考在计时前校验位模式。计时函数本身禁止内联，并用编译器屏障保留运行时函数指针，使三次测量共用一个间接调用循环。

**计时器修正：**原框架的局部 lambda 被 Clang 展开为三份循环；轮换采样顺序不足以消除“较快的两个 A 中取最小值”带来的循环位置偏差。未改动且链接到同一地址的整数入口仍出现约 0.8× 的短输入比值，暴露了问题。因此保留被替代的样本，但最终数据改用单一 `measure` 函数的同一循环体。该发现也限制了上一批归档中亚纳秒级负结果的解释：它们是当時計时器的观测值，不应直接归因于归约算法。

最终冻结版本使用 Zig 0.16.0 + Clang 21、ReleaseFast x86-64-v3，在 i9-13900K 的 CPU 4（P）/24（E）串行计时；两个导出声明布局，每布局每核心三个进程，每进程十二轮，六种顺序轮换 A/A/B。每轮取两次旧版调用较快者 / 新版耗时，再取进程内及进程间中位数。固定种子数据、27 个长度含完整 0…9；i16→i64 saturating 和 u64 wrapping 未修改，保留为额外布局/测量对照，不把它们的波动声称为优化收益。

单一计时循环复验包含 12 个进程、432 个条件；A/A 配对中位数为 0.983–1.013。未修改整数的 0…3 项条件恢复为约 1.000×，但部分中长条件仍有噪声，不进行增益解读。下表范围覆盖两个核心及两种布局，不是置信区间：

| 输入长度 | f32 旧/新耗时 | f64 旧/新耗时 |
|---|---:|---:|
| 0–1 | 0.798–1.000× | 0.800–1.000× |
| 2–3 | 0.750–1.125× | 0.750–1.000× |
| 4–6 | 1.320–2.752× | 1.291–2.499× |
| 7–129 | 1.383–5.911× | 1.391–5.696× |
| 1,023–8,193 | 3.010–4.045× | 2.741–3.724× |

**负证据：**单项在 reversed/P 核布局增加约 0.186 ns；2/3 项部分条件增加约 0.16–0.49 ns。4/8 叶加入后 LLVM 为私有 helper 生成跳转表，确实改变短输入路径；不把所有差异都归为计时器问题。全部小于 0.97× 的条件和绝对耗时保留在 `summary.txt`。这批接受不到 0.5 ns 的已观测短调用损失，以换取实际归约工作量的下降；不声称全长度无退化。

这些结果是相同数值契约的旧 Zev 对照，不是 Highway/Fearless 的对比，不证明已超越行业最佳，也不代表应用端到端提升。

## 复跑

[源码、逐轮样本、修正前对照、对象和验证日志](archives.md) (`tree_sum_leaves/benchmark.tar.gz`)。在独立目录解包，校验后再构建；`run.sh` 的核心编号为本机值，异机需显式调整：

```sh
sha256sum -c SHA256SUMS
python3 -B summarize.py raw | diff - summary.txt
bash build.sh /path/to/zev
bash run.sh repeated
python3 -B summarize.py repeated
```

最小正确性入口：

```sh
zig test src/root.zig --test-filter sums -O ReleaseSafe -mcpu=x86_64_v3
zig build test-reduce-memory -Doptimize=ReleaseSafe --summary all
zig build test-reduce-memory -Doptimize=ReleaseFast -Dcpu=x86_64_v3 --summary all
zig build test-reduce-memory -Doptimize=Debug -Dcpu=baseline --summary all
```
