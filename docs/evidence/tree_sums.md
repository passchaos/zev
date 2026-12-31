# 确定性树归约

本批优化 `sumTree` 和 `sumTreeAs`，不改变公共签名、浮点严格求值、相邻配对树、空输入和整数转换契约。

## 实现与语义

- 浮点及 `.checked` / `.saturating` 整数仍沿同一棵树求值。非空私有 helper 直接处理两项和三项叶块，减少递归调用。三项明确计算 `(a + b) + c`，不能改成 `a + (b + c)`。
- 较大子树按 `floorPowerOfTwo(len - 1)` 分割，等价于原来的逐次倍增循环。特别是长度为 `2^k` 时，分割点仍是 `2^(k-1)`。
- `.wrapping` 整数加法是模 `2^bits(Acc)` 的加法，满足结合律，因此复用线性 `sumOrderedAs`，避免整棵递归树。每个输入仍先经过原有 `@intCast`；这不是把输入转换改成截断。本批未将此改写用于饱和整数、受检查整数或浮点。后续已单独证明并优化[无符号 Acc 的饱和加法](unsigned_saturation.md)；signed saturation、checked 和浮点仍保留各自指定的树。
- 公共入口先处理空输入与单元素，避免它们进入递归栈帧。空浮点结果仍为正零，单元素保留其位模式。

[实现](../../src/reduce.zig) · [独立逐轮参考测试](../../src/reduce_tests.zig)

## 性能口径

基线固定为 `f5c24de`。Zig 0.16.0 编译旧、新实现到同一对象，Clang 21 将 C ABI 计时器链接到同一 ELF；每个 Zig 模块都单独声明 ReleaseFast 和 x86-64-v3。改变导出声明次序另外生成一份代码布局。计时调用包含公共归约入口，长度在运行时传入，没有 LTO。

输入是固定种子的合成数据，包含 26 个长度：0、1、2、3、4、5，以及多组二次幂附近长度，最长 8,193。f32、f64、u64 wrapping、i16 到 i64 saturating 分别计时；独立 scratch 数组逐轮相邻配对检查结果，校验与分配均在计时外。

最终复验在 i9-13900K 的 CPU 4（P 核）和 CPU 24（E 核）串行运行。每核、每布局三个独立进程，每进程十二轮，轮换旧版 A/A 和新版的六种计时顺序。每轮使用两条旧版耗时中的较快者与新版配对，再取进程内中位数和三个进程的中位数。A/A 是对同一旧入口的重复调用，用来显示测量噪声，不是两个不同编译器产物。

12 个进程文件覆盖 416 个类型、长度、核心和布局条件，A/A 配对中位数范围为 0.972–1.019。下表为同组条件的旧版 / 新版耗时比范围，不是置信区间：

| 输入与累加 | 2–5 项 | 7–129 项 | 1,023–8,193 项 |
|---|---:|---:|---:|
| f32 严格树 | 1.593–5.149× | 1.882–2.612× | 2.210–2.408× |
| f64 严格树 | 1.717–5.140× | 1.799–2.863× | 2.139–2.549× |
| i16 → i64 饱和树 | 1.561–5.463× | 1.771–2.878× | 1.922–2.517× |
| u64 wrapping | 2.234–4.739× | 3.893–22.304× | 8.998–14.055× |

**后续测量限定：**[固定叶节点一轮](tree_sum_leaves.md) 的未改动整数对照暴露了原计时器多循环布局偏差；后续已改为同一 `measure` 循环。因此本页亚纳秒级差异是当时框架的观测值，不能单独归因于实现；原始记录不改写。

**负证据：**空输入在八个条件下低于 0.97×；CPU 24 的浮点和饱和路径约为 0.800–0.807×，增加约 0.242–0.244 ns。CPU 4 的 f64 空输入为 0.866–0.965×，增加约 0.095–0.137 ns。所有低于 0.97× 的条件及绝对耗时均保留在归档的 `summary.txt`。本批选择减少实际归约工作量，不为这个亚纳秒级退化增加 ISA 特判或强制内联约束。

[计时器、两种布局、逐轮样本、对象与摘要](archives.md) (`tree_sums/benchmark.tar.gz`)

这些是同契约旧版的微基准，**不是 Highway/Fearless 的性能比较，也不是实际应用的端到端收益**。没有据此调整任何 runtime Plan 的默认档位。

## 验证与复跑

新增测试用独立 scratch 数组逐轮配对，覆盖八种标准整数元素、相同/宽化累加类型、三种溢出模式、0…129 全部长度及多组 `2^k±1` 到 4,097。额外用例覆盖窄累加器、跨 signedness 转换，以及树中不溢出但线性 checked fold 会溢出的 `{127, 0, 1, -1}`；编译负例明确拒绝 `.wrapping` 将 u16 的 256 转入 u8。浮点逐位比较覆盖消去、次正规数、负零、较长边界和编译期调用；NaN 只要求正确传播，不制定跨平台 payload。私有分割函数另测所有可表示 usize 二次幂附近值及 usize 最大值，不构造巨大切片。

本机 ReleaseSafe 完整核心与保护页回归为 **88/88**；隔离工作树排除了并发位图算法改动。定向 sums 的 baseline Debug（默认后端及显式 LLVM）、baseline ReleaseFast、x86-64-v3 ReleaseSafe 各 **8/8**，AArch64 和大端 PowerPC64 的 ReleaseSafe QEMU 执行各 **8/8**。编译负例门禁为 **21/21 构建步骤**。Wasm32 WASI ReleaseSafe 仅交叉编译通过，不计目标执行。

独立归约对象中，baseline 分割使用 `BSR`，没有 `LZCNT/SHLX` 或 AVX 指令；x86-64-v3 对象使用合法的 `LZCNT/SHLX`。归档保留两份完整反汇编。本项只描述这些对象，不冒充整个链接程序的 ISA 审计。

```sh
zig build test-core-negative -Doptimize=ReleaseSafe -Dcpu=x86_64_v3 -j1 --summary all
zig test src/root.zig --test-filter sums -O ReleaseSafe -mcpu=x86_64_v3
zig test src/root.zig --test-filter sums -O Debug -mcpu=baseline
zig test src/root.zig --test-filter sums -O Debug -mcpu=baseline -fllvm
zig test src/root.zig --test-filter sums -O ReleaseFast -mcpu=baseline
zig test src/root.zig --test-filter sums -O ReleaseSafe -target aarch64-linux-musl \
  --test-cmd qemu-aarch64-static --test-cmd-bin
zig test src/root.zig --test-filter sums -O ReleaseSafe -target powerpc64-linux-musl \
  --test-cmd qemu-ppc64-static --test-cmd-bin
```

性能归档在独立目录解包后复跑（需要 Git 历史中的基线提交、Zig 0.16.0、Clang 21，且宿主支持 x86-64-v3）：

```sh
sha256sum -c SHA256SUMS
python3 -B summarize.py raw | diff - summary.txt
bash build.sh /path/to/zev
bash run.sh repeated
python3 -B summarize.py repeated
```

`run.sh` 的 CPU 4/24 是本机选择，其他机器应显式选择合法且互不竞争的核心。原始样本留在 `raw`，复跑写入不同目录，不覆盖原始数据。
