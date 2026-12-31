# 整数相邻配对树的固定叶节点

本轮基线 `adf6a48`。修改 `src/reduce.zig`，公共 API、checked / wrapping / saturating 语义、逐元素 `@intCast` 及 runtime 默认策略不变。

## 实现

`intTree` 的 4/8 元素叶节点直接写出同一棵相邻配对树，避免递归拆成多个 1/2 元素叶。8 项先计算左半树，再计算右半树，最后相加，保留每一次 checked/saturating 加法；不能用线性归约替换 signed saturation 或 checked 树。

非结合路径的 2/3 项在公共边界处理，避免进入较大的叶节点树函数栈帧。已有 wrapping SIMD、u8/u16 饱和 SIMD 和 unsigned saturation 前门没有改变。没有新增 ISA 特判或默认候选提升。

## 正确性与访存

新增独立逐轮 scratch 参考：i8/i16/i32/i64 的四项 5⁴ 全组合（两端极值、零、±1）、八项 3⁸ 全组合（两端极值、零），以及树合法而线性 checked 累加会溢出的 4/8 项输入。另覆盖 i16→i8 窄累加和编译期计算。保护页测试增加 signed checked/saturating 的元素对齐、两侧页边、短长长度及二次幂边界。

主集成复核（Linux x86-64，Zig 0.16.0）：

```sh
zig test src/reduce_tests.zig -OReleaseSafe -fllvm --test-filter sums --test-filter 'signed integer fixed leaves'
zig build test-core test-reduce-memory -Doptimize=ReleaseSafe -j1 --summary all
zig test src/reduce_tests.zig -OReleaseSafe -target aarch64-linux-musl --test-filter 'signed integer fixed leaves' --test-no-exec -femit-bin=/tmp/zev-integer-leaves-arm
qemu-aarch64-static /tmp/zev-integer-leaves-arm
```

- 主复核 ReleaseSafe 定向测试 **13/13**；最终核心+归约保护页 **82/82**（77+5），6/6 构建步骤通过。
- 专项执行的 ReleaseFast LLVM/native 定向测试 **13/13**；Debug 默认与 LLVM 的 fixed-leaf 定向各 **2/2**。ReleaseSafe/ReleaseFast 独立 sumTreeAs 保护页各 **2/2**。
- 主复核 AArch64 Linux musl 的两个 fixed-leaf 测试在 QEMU **2/2 实际执行通过**。模拟器不证明吞吐。
- Wasm32 WASI ReleaseSafe fixed-leaf 测试**仅编译**通过，本轮未执行。

## 性能筛选与限制

同一 ELF 内旧、新模块分别经过 noinline 公共调用，CLOCK_MONOTONIC 计时。i8/i32、checked/saturating、15 个长度共 60 形状；每形状 300,000 次调用、五轮交替顺序，报告各自最小耗时之比。原始数据及复跑脚本见[归档](archives.md) (`integer_tree_leaves_screen.tar.gz`)。这是合成定向微基准，**不是置信区间、行业对照或端到端收益**。

在 i9-13900K 的 CPU 6/8，专项 ReleaseFast 两核观测：4 项为旧版的 1.750–1.863×，8 项为 3.550–5.089×，1025 项为 2.554–3.810×。主复核重新编译并在 CPU 6 执行，独立从原始整数纳秒复算全部 60 条比值；4 项为 **1.750–1.857×**，8 项 **3.514–4.801×**，1025 项 **2.624–3.755×**。

**负证据：**专项 CPU 8 的 3 项 i8 saturation 为 0.917×，每调用约增加 0.09 ns；CPU 6 同形状持平，主复核的 60 形状没有低于 0.97 的结果。前期布局曾出现 singleton ReleaseSafe 0.889×，最终观测持平。不能因此声称所有 tiny 输入、布局或其他微架构绝不退化。本轮保留减少递归工作的实现，同时完整保留短输入的取舍记录，不将局部收益解释为整个 Zev 领先。

复跑：解压归档，设置 `ZEV` 为包含基线的仓库、`ZIG` 为原版 Zig 0.16.0 路径，运行 `./run.sh`；`CPU=8` 或 `MODE=ReleaseSafe` 可切换核/优化等级。需要 Linux x86-64、支持当前 native 编译 ISA 的硬件和 `taskset`。新实现 SHA256：`3a889b067758ac1324250dab9e918f9705c5ecae2ce7b29adad5d50dfed2fb96`。

未完成其它硬件、真实消费分布、端到端性能与拟发布提交的完整远端矩阵；本轮不能标记为“业界最佳已经达成”。
