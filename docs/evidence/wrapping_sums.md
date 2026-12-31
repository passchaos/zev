# 同类型 wrapping 归约与真实 Highway 对照

后续已增加 [u16→u32/u64 wrapping 宽累加](wrapping_widen.md)，独立记录其正确性、真实 Highway 对照及短输入回退；下文保留本批同类型实现的历史范围。

本批将 `sumOrderedAs(T, T, src, .wrapping)` 的运行时路径改为四路 native SIMD 累加；`sumTreeAs` 的 wrapping 分支复用它。输入不足一个 native vector、无 native 多 lane 或 comptime 时仍使用标量。仅优化输入类型与累加类型**完全相同**的情况，跨类型 `@intCast`、checked、饱和和严格浮点路径没有改变。

## 实现与契约

独立内核位于 `src/reduce/wrapping.zig`，公共检查和分派仍在 `src/reduce.zig`。模加法允许重排：向量内部用 `+%`，四个累加器也用 `+%` 合并；Zig 0.16 的整数 `@reduce(.Add)` 明确定义为 wrapping，而非 checked。最后只读精确标量尾部，不重叠计数、不要求 padding。每个完整块加载前均检查剩余长度。

筛选比较过 2/4 路、首块初始化/零初始化、独立函数、混合短路径、掩码重叠尾部等版本，最终保留简单的四路零初始化，未增加机器/长度特例。LLVM 产生 `VPADDQ`，旧版相同入口为标量加法依赖链。只对 u64 给出性能数据；其他标准整数有功能验证，没有推断相同加速比例。

## 正确性与错误变异

- 扩展 sums：8 种标准有/无符号整数，长度 0…257、至 4097 的二次幂邻域、偏移 0…7、全位随机模式、min/max 交替、全 max；两种公共 API 都与独立逐轮 scratch 树对照。comptime 有小规模同合同检查。
- baseline Debug 默认后端/LLVM、baseline ReleaseFast、v3 ReleaseSafe 各 **9/9**。AArch64 与大端 PowerPC64 ReleaseSafe QEMU 各 **9/9**；WASI ReleaseSafe 仅编译通过。
- 不包含并发位图修改的隔离树：核心 **72/72**，归约保护页 Debug/baseline、ReleaseSafe/v3、ReleaseFast/v3 各 **4/4**。既有浮点和饱和 fixture 保留，新增 wrapping 精确边界和独立 `+%` oracle。
- 独立变异把主向量 `+%=` 改成 `+=`：ReleaseSafe sums 在运行期触发 `integer overflow` / SIGABRT；插入 volatile 额外尾读：ReleaseFast wrapping 保护页在运行期触发真实 SIGSEGV。未修改候选本身，所有变异先编译成功，对应无变异对照通过；禁用了 core dump。

## 真实行业实现与测量方法

基线 Zev 为 `fd52ddd2946983760d44daa1dfef483513615b3c`。实际 Highway 固定于 `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`，不是 compatibility shim。三种 Highway 实现分别用 1/2/4 个 AVX2 累加器，在循环后水平归约一次并精确读取尾部，均与模 2^64 合同一致。

主机 Intel i9-13900K；Zig 0.16.0 ReleaseFast x86-64-v3；Clang 21 和 GCC 13 分别构建 Highway 与同一 driver，构成两个独立比较组。每个 Zig 模块重复优化/CPU 参数。相同 ELF、相同 C ABI、无 LTO，所有路径共享一个 noinline 间接调用计时循环。静态同 ISA 比较，不测动态 dispatch。

每组两种导出布局、CPU 4（P）/24（E）、各三个独立进程，每进程十二轮；完整构建结束后串行计时。符号表确认两种布局实际交换了 old/new 地址顺序。每个进程计时前用独立 volatile 标量 unsigned oracle 校验五种模式、157 个长度、八个偏移、六个 slot，共 37,680 次比较。

计时为固定满位随机输入，地址 8 mod 64，52 个长度含完整 0…33，最长 65,537。A/A、新版、三种 Highway 共六个 slot 用轮转/反序均衡位置。每轮取较快 A/A / 新版，以及三种 Highway 最快值 / 新版，再取进程内与跨进程中位数；比值大于一有利于 Zev。逐轮取最小值保守地偏向对手，不是可部署的 Highway dispatcher；每个固定 Highway 实现的比值也完整保留。范围不是置信区间。

## 冻结版本结果与负证据

最终快照流程共 **24 个独立进程、416 个聚合条件**。1,023–8,193 项的比值范围如下（两种布局、全部所测长度）：

| C++ 编译器 / 核心 | 旧 Zev / 新 Zev | 每轮最快 Highway / 新 Zev |
|---|---:|---:|
| Clang 21 / P | 3.414–4.548× | 0.966–0.998× |
| Clang 21 / E | 1.919–2.716× | 0.885–1.001× |
| GCC 13 / P | 3.401–4.589× | 1.036–1.194× |
| GCC 13 / E | 1.938–2.716× | 0.942–1.032× |

65,535–65,537 项时，旧版对照 P 核 3.444–3.486×、E 核 1.896–2.128×。对最快 Highway，Clang/P 为 0.997–1.000×，Clang/E 为 0.877–0.952×；GCC/P 为 1.190–1.199×，GCC/E 为 0.913–1.012×。A/A 条件中位比值整体为 0.998–1.004。

**结论不是“已胜过行业最佳”。** 对 GCC 构建的 Highway，P 核长输入有优势；但 Clang 构建的最快对手仍基本持平或更快，尤其 E 核。因此本轮交付的是明确改善旧版的 SIMD 路径，以及可持续复跑的真实竞争对照。

**短输入退化必须保留：** Clang 某些 0/9/10/17/18 项约为旧版的 0.666–0.75×，最多增加约 1.11 ns。GCC/E 核 primary 长度 9、reversed 长度 10 分别约 0.289×/0.284×，增加约 6.03/6.17 ns；其他短条件也可能变慢。这两个严重条件没有删除或混入总体均值掩盖。先前独立构建的复验同样出现 GCC/E 长度 9 退化约 6.03 ns；尚未确定具体微架构原因，不把它简单归为噪声，也不声称短输入无回退。

## 证据与复跑

[完整归档：源码快照、24 个进程原始数据、初筛及独立复验、对象/ELF、变异与验证日志](archives.md) (`wrapping_sums/benchmark.tar.gz`)。解包后可用 `sha256sum -c SHA256SUMS` 校验，并按包内 README 复算两个 summary；最终 baseline 对象使用 PADDQ，未发现 AVX/LZCNT/SHLX。编译拒绝门禁 **25/25 步**通过。

基准入口见 `tools/benchmark_wrapping.py` 和 `bench/wrapping/README.md`。工具在编译前复制全部本地 Zig 依赖及 harness，验证复制前后身份，并从快照构建两种布局，避免并发修改污染身份。输出目录保留候选源码、基线、命令、编译器版本、CPU 信息、对象/ELF/原始数据 SHA256 和反汇编。

汇总强制核对 metadata 的 CPU/layout/process/round 完整矩阵和原始 CSV 哈希，拒绝缺文件、缺轮次、重复轮次、非有限耗时等；其 16 项测试在普通 Python 和 `-O` 下均通过，不依赖可被关闭的 assert。

```sh
python3 -B tools/benchmark_wrapping.py --highway /path/to/highway \
  --output /tmp/opencode/new-wrapping-clang --cpus 4,24
python3 -B tools/benchmark_wrapping.py --highway /path/to/highway \
  --output /tmp/opencode/new-wrapping-gcc --cpus 4,24 --cxx g++
python3 -B -m unittest discover -s bench/wrapping -p 'test_*.py'
zig test src/root.zig --test-filter sums -O ReleaseSafe -mcpu=x86_64_v3
zig build test-reduce-memory -Doptimize=ReleaseSafe -Dcpu=x86_64_v3 --summary all
```

输出目录必须不存在，CPU 编号须按实际主机调整。不把这个静态 u64 workload 的结果扩大成已超越所有行业实现。

后续对短输入退化进行了[尾部候选复验](wrapping_tails.md)：80 个正式进程未支持采纳改写，发布实现保持本批版本。该记录也补充了跨进程快/慢状态的证据，避免把前述退化误认为已确定的静态对齐问题。
