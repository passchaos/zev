# 无符号累加器的饱和归约

本批仅优化 `sumTreeAs(T, Acc, src, .saturating)` 且 **Acc 为 unsigned** 的情况。长度大于 3 时复用线性 `sumOrderedAs`，小输入保留原边界和树。wrapping、checked、signed saturation 与浮点实现不变。

后续同类型 u8/u16 的运行时 SIMD 加速、短输入取舍和真实 Highway 对照见[饱和向量归约](saturating_vectors.md)；本页保留这次线性 fold 改写的历史验证。

## 等价性与转换契约

令 `M = maxInt(Acc)`，合法输入先经 `@intCast` 转换到 `[0,M]`。数学上 `a ⊕ b = min(a+b,M)` 满足结合律、且零是单位元，树与线性累加结果都为 `min(所有输入之和,M)`。实际实现继续用 Zig `+|`，不以可能溢出的普通 `+` 代替。

限制看 **Acc 的 signedness**，不是 T。因此有效的 signed→unsigned、窄 accumulator，以及 u0/u1 也适用。每个输入仍需可表示于 Acc；达到 M 后**不能提前返回**，否则会漏掉后续非法转换。例如以下两例都必须失败，而不是返回 255：

```zig
sumTreeAs(u16, u8, &.{ 255, 0, 0, 256 }, .saturating);
sumTreeAs(i16, u8, &.{ 255, 0, 0, -1 }, .saturating);
```

signed saturation 不满足上述结合律，不能套用该改写。checked 的树中间溢出顺序也没有改变。

运行时的大输入调用禁止内联，避免循环体干扰短输入边界；编译期显式直接调用同一个 fold。测试曾检出 `never_inline` 无法在 comptime 求值，以及把 `@inComptime()` 放进 `@call` 的编译期参数上下文会被拒绝的问题；最终使用调用前独立判断，保留编译期 API 支持。

## 正确性验证

定向 sums 继续使用独立逐轮 scratch 树参考，覆盖标准整数同宽/宽化、窄化、跨 signedness、所有溢出模式、0…129 与长二次幂邻域。新增 unsigned saturation 的 signed/narrow 输入、达到 max 后继续处理零/正数、u0/u1 及 runtime/comptime 对照；新增两个编译拒绝用例防止饱和后的提前返回。

独立 runtime 消费程序从真实 argv 生成非法转换，不依赖常量折叠。Debug 默认 x86 后端、ReleaseSafe LLVM 各执行两个非法用例及一个合法对照：合法得到 255；非法由精确匹配 cast panic 的 handler 返回 77。独立早退变异在四个非法执行中全部错误成功，并被脚本识别为失败；两个合法对照仍通过。不开启安全检查的 ReleaseFast 不以非法输入作为测试契约。

验证结果：隔离工作树完整核心 **71/71**，baseline Debug/ReleaseFast、v3 ReleaseSafe 的 sums 各 **8/8**；AArch64 和大端 PowerPC64 QEMU 各 **8/8**；编译拒绝门禁 **25/25 构建步骤**。Wasm32 WASI ReleaseSafe 仅编译通过。

保护页 fixture 泛化而非复制：保留两项浮点测试，增加上述四种整数类型的独立逐轮饱和参考，覆盖零、稀疏不饱和、高值饱和、元素偏移及紧邻页边界，整数部分新增 15,664 次结果检查。隔离工作树的 baseline Debug、v3 ReleaseSafe/ReleaseFast 各 **3/3**。baseline 归约对象未发现 AVX、LZCNT 或 SHLX；本次未改变运行时 ISA 选择。

## 性能口径

增量基线固定为 `169127984808014c9f3e8609be0d9876f358b843`。Zig 0.16.0、Clang 21，ReleaseFast x86-64-v3，新旧对象链接同一 ELF；所有 Zig 模块显式重复优化/CPU 参数。采用上一轮修正后的单一 noinline 计时函数，共用间接调用循环，归约 wrapper 正常编译。

测量 u8→u8、u64→u64、i16→u8、u8→u64 四种饱和累加；输入仅元素对齐，27 个长度含完整 0…9。三种数据分别是全零、每 257 项一个 1、固定种子随机合法非负值。前两类总和不饱和；随机值会使同宽/窄化很快饱和，但 u8→u64 不会饱和。无提前退出，所以计时包含所有输入的处理。计时前用独立逐轮饱和参考校验结果。

冻结后在 CPU 4（P）和 CPU 24（E）串行复验，两种导出布局，每核每布局三个独立进程、每进程十二轮，轮换 A/A/B 六种测量次序。每轮以较快旧 A/A 耗时 / 新耗时配对，再取进程内及进程间中位数。不把探索用 CPU 6/18 初筛结果当作最终验证，也不把旧版对照称为行业最佳对照。

12 个进程共 1,296 个条件，A/A 配对中位数范围 0.967–1.048。1,023–8,193 项的旧/新耗时比范围如下（跨核心/布局/长度；不是置信区间）：

| 输入→Acc | 全零/稀疏不饱和 | 随机合法值 |
|---|---:|---:|
| u8→u8 | 5.417–6.262× | 7.038–8.995× |
| u64→u64 | 5.436–6.629× | 9.070–11.510× |
| i16→u8 | 5.410–6.690× | 7.186–9.247× |
| u8→u64 | 4.718–6.500× | 4.714–6.435× |

**负证据：**u8→u64、长度 6、reversed/E 核布局约为 0.750–0.755×，增加 1.87–2.14 ns；部分 0/1/3 项条件增加约 0.05–0.27 ns。保留 `summary.txt` 的全部低于 0.97× 条件，不声称短输入完全无退化。没有用单次布局结果增加长度 6 的特殊分支。

## 复跑

[基准、源码、原始样本、反汇编、转换检查与变异证据](archives.md) (`unsigned_saturation/benchmark.tar.gz`)。独立目录解包后：

```sh
sha256sum -c SHA256SUMS
python3 -B summarize.py raw | diff - summary.txt
bash build.sh /path/to/zev
bash run.sh repeated
python3 -B summarize.py repeated
python3 -B safety/replay.py /path/to/zev /tmp/opencode/new-saturation-check
```

最后一个目录必须尚不存在。性能脚本 CPU 4/24 是本机编号，异机需显式调整。安全检查复跑已在新目录执行通过，使用归档源码加固定基线依赖，不依赖当前实现恰巧相同。常规定向门禁：

```sh
zig test src/root.zig --test-filter sums -O ReleaseSafe -mcpu=x86_64_v3
zig build test-core-negative -Doptimize=ReleaseSafe -j1 --summary all
zig build test-reduce-memory -Doptimize=ReleaseSafe -Dcpu=x86_64_v3 --summary all
```
