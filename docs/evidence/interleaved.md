# 精确交错布局与消费方性能

本批择优吸收 Highway 的描述符/逻辑宽度分离、2/3/4 通道交错访存，以及 Fearless 的精确四通道内存契约；`jxl_simd` 提供图像布局与小块转置的真实需求参考。目标是让普通 Zig 消费内核更容易获得最佳合法 SIMD 实现。参考版本为 Highway `63b07a61fa8db942df81ef573bff4400c5442986`、Fearless `a0fac979d4c859921e0b337496445494cc1167a6`，jxl-rs 的参考范围见 [jxl_simd_reference.md](../jxl_simd_reference.md)。

## 接口与实现成本

`Block(T, width)` 新增：

- `loadInterleaved(channels, src) -> [channels]D.V` 和 `storeInterleaved(channels, dst, values)`。
- `Full.loadInterleaved` / `Full.storeInterleaved`，offset 按帧计。
- `Tail.loadInterleavedOr(channels, src, [channels]T)` / `Tail.storeInterleaved`，offset、len 按帧计，fill 按通道提供。

支持十种标准元素、2/3/4/8 通道与 1–64 的二次幂逻辑宽度。连续输入的顺序是 frame 0 的全部通道、frame 1 的全部通道，以此类推。只要求元素对齐；容量在帧单位验证后才计算地址，尾部只读写有效帧，不形成无效源地址、不要求 padding，浮点位模式不参与算术。

通用完整块先连续加载向量，再用静态重排网络完成布局：2/4/8 通道递归 zip/unzip，3 通道使用编译期索引的 shuffle 网络。尾部递归拆成精确的较窄块，最后合并或抽取向量部分；单 lane 不生成不存在的零宽描述符。它提供精确的通用能力，尚未测量所有形状的吞吐。

AArch64+NEON 的 128-bit 通道向量直接使用 LD2/3/4、ST2/3/4；64-bit 通道向量对不超过 32-bit 的元素使用对应结构指令。直接入口为 `intrinsics.aarch64.loadInterleaved128/storeInterleaved128/loadInterleaved64/storeInterleaved64`，在编译期拒绝错误架构、缺失 NEON、错误通道数与不可用的 64-bit 元素组合。逻辑宽度不提升对象的 ISA。

x86-64 LLVM AVX2 对 32 lane 的 `u8`/`i8` 三通道写入使用独立重排网络。精确 96 字节写入、指令审计与 PNG 索引展开对照见 [AVX2 三通道字节交错写入](avx2_rgb_store.md)。

## 按消费方选择算法

[examples/interleaved.zig](../../examples/interleaved.zig) 提供普通切片 RGB/RGBA 通道交换和立体声合并。RGB 使用三通道布局，立体声直接将两个平面向量写成两通道帧。RGB/RGBA 允许完全原地或不相交的处理范围，保留不完整尾帧及输出后缀；立体声输出须与两路处理输入不相交。

纯 RGBA 的 R/B 交换只需字节排列。实测后选择每轮预加载四个 16-byte 向量，再 shuffle 和存储；最终形成成对 LDP/STP 与独立 TBL。剩余完整 16-byte 块继续排列，最后至多三个像素使用精确 32-bit 读取、REV/ROR 和写入。预加载全部四块保持完全原地的正确性，也让编译器合并访存。交错接口用于需要通道向量的计算，不强迫纯排列先拆分平面。

[consumer_instructions.json](interleaved/consumer_instructions.json) 记录最终比较程序的五个具名内核、全部指令及产物摘要。它核对这些函数仅使用基线 AArch64+NEON，不替代消费程序整体的 runtime ISA 隔离审计。

## 真实库测量与淘汰记录

比较调用真实 Highway `LoadInterleaved4/StoreInterleaved4` 和 Fearless `u8x16::load_four_interleaved/store_four_interleaved`，不使用代替它们的自写实现。三方使用相同四参数、noinline C ABI，处理同一输入和输出容量，按 64-byte 完整 RGBA 块与精确余项工作。Zev 与 Highway 为 native 优化，Fearless 使用实际 NEON 实现，完整编译器命令和版本在归档中。

每次测量运行五个独立进程；每个长度有 20 轮，每轮轮转并反转六种模式的顺序。每个样本返回值、逐字节输出和首尾哨兵均验证，配对 bootstrap 在每个进程内计算 95% 区间。输入有一字节偏移，测量循环重复使用缓冲区；这是本机 RGBA 布局微基准，不是冻结业务负载、冷缓存或完整 Plan 校准。

选中 `selected_preload` 的结果如下。时间是五个进程中位数的中位数；加速比是五个进程配对加速比中位数的中位数，详细区间保留在 [summary.json](interleaved/summary.json)。大于 1 表示 Zev 更快。

| 字节数 | Zev ns | Highway ns | Fearless ns | Highway / Zev | Fearless / Zev |
|---:|---:|---:|---:|---:|---:|
| 4 | 1.17 | 1.17 | 1.18 | 1.00 | 1.00 |
| 60 | 2.58 | 3.74 | 8.35 | 1.50 | 3.33 |
| 64 | 1.42 | 1.41 | 1.89 | 1.00 | 1.33 |
| 68 | 1.41 | 1.88 | 2.35 | 1.33 | 1.67 |
| 252 | 3.60 | 5.84 | 11.08 | 1.62 | 3.12 |
| 256 | 3.76 | 4.25 | 5.42 | 1.13 | 1.44 |
| 260 | 3.37 | 4.73 | 5.89 | 1.41 | 1.76 |
| 4096 | 56.17 | 64.09 | 75.87 | 1.15 | 1.36 |
| 65536 | 1143.55 | 1201.50 | 1283.86 | 1.08 | 1.14 |
| 1048576 | 17239.50 | 17698.00 | 19427.13 | 1.02 | 1.12 |

64-byte 的 Highway 配对区间有进程低至 0.861，不能声明全部长度稳定领先；60-byte 的同轮交错完整块加融合尾部候选约为 2.13 ns，比选中路径快，但在完整块及较长输入上更慢。1 MiB 的 Highway 收益约 2%，仅证明当前宿主/本输入的观测。没有据此改变运行时默认策略。

[measurements.tar.gz](interleaved/measurements.tar.gz) 保存八批运行的源快照、完整命令、摘要及五份原始 JSONL，SHA-256 清单见 [archive.json](interleaved/archive.json)：逐 lane 尾部、私有缓冲尾部、较窄向量尾部、NEON64 尾部、融合尾部、全量字节排列候选、顺序 RGBA 访存、选中的预加载版本。逐 lane 与私有缓冲版本虽满足契约，实际短输入成本明显更高，因此未采用。历史绝对时间不跨批次直接作为配对收益；采用决定来自同轮模式比较和选中版本的完整复测。

`test-interleaved-evidence` 校验八批归档的所有文件摘要，独立复算选中版本五个进程的 6,600 个样本、中位数、p95 和配对 95% 区间，并核对最终指令报告与测量产物的同一摘要。它不进行新的机器测量，也不提升默认策略。

## 针对性验证与范围

本批使用原版 Zig 0.16.0。完整检查命令与退出码见 [checks.json](interleaved/checks.json)：本机 Debug/ReleaseSafe/ReleaseFast 的交错布局、消费与六项编译负例；x86 baseline/v3、ARM baseline/无 NEON、RISC-V baseline、Wasm scalar/SIMD 的 ReleaseSafe 编译；Linux ARM 最终结构指令检查。

语义测试覆盖十种元素、全部支持通道、1–64 的二次幂 u8 宽度、chunk offset、所有所测宽度的尾长、逐通道 fill、f32/f64 quiet/signaling NaN 与符号零位模式、输入和输出保护页。消费测试覆盖容量、偏移、原地交换、alpha、不完整帧与保护页。交错布局与消费测试每种本机优化等级各 11/11 通过；跨目标编译不计为目标执行或吞吐通过。

最终结构指令验证程序实际调用 21 个导出函数并核对结果，避免未调用函数被链接器裁剪。本机执行及 [neon_macos.json](interleaved/neon_macos.json)、[neon_linux.json](interleaved/neon_linux.json) 分别验证所有 128/64-bit 元素 arrangement 和 2/3/4 通道，每个入口恰好有一条对应结构加载和存储，且只需要基线 AArch64+NEON。Linux 产物尚未在本机执行。

CI 增加 native 布局/消费、六项拒绝、归档复算、macOS 最终指令及执行、Linux 跨目标编译和 ARM 最终指令步骤；`test` 纳入消费与负例，release-gate 纳入归档复算，AArch64 另纳入最终指令及实际入口执行。远端本提交的结果仍待取得，本批没有执行整个 release-gate。

`17ea10f` 的 Linux CI 已通过 native 交错测试与跨目标交错编译，后续 Wasm Debug 在校验 scalar 模块时失败。该函数在原版 Zig 0.16.0 下有 70,876 个局部变量，超过 Wasmtime 的限制。将测试按宽度和通道拆到独立函数后，scalar 模块的最大值降至 43,669，逐组校验保持一致。验证器也识别 Zig 的混合成功/跳过摘要，并要求失败数为零。本机 Wasmtime 52 的 scalar（禁用 SIMD）和 SIMD128 模块各 33 项通过，保护页检查各跳过 1 项。禁用 SIMD 的引擎在实例化前拒绝 SIMD128 模块。原始错误和修复后的产物摘要与执行结果见 [wasm_debug_execution.json](interleaved/wasm_debug_execution.json)。[Linux CI](https://github.com/passchaos/zev/actions/runs/51012447733/job/157491872531)

RGB/立体声吞吐、其他 CPU 的布局性能、通用三/八通道和宽逻辑向量的消费成本、真实工程集成、冻结 CRC/lexical 分布以及完整目标设计的发布矩阵继续保留为未完成项，见 [current_gaps.md](../current_gaps.md)。

```sh
zig build test-interleaved test-interleaved-examples test-interleaved-negative -Doptimize=ReleaseSafe -j1
zig build test-interleaved-codegen test-interleaved-codegen-run -Doptimize=ReleaseSafe -j1
python3 tools/benchmark_interleaved.py --zig /path/to/zig --highway /path/to/highway --fearless /path/to/fearless --output /tmp/zev-layout-comparison --processes 5
```
