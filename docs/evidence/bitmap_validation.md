# 位图定向验证

位图计数的边界错误可能同时破坏容量校验和后续写入，因此优化不能只依赖吞吐对照。本批添加直接检查内部 `Window` 的逐位参考测试，以及较小的迭代入口；不更改已发布的计数、压缩或展开算法，也不据此宣称吞吐领先。

## 测试入口

- `test-bitmap`：共享 `src/root.zig`，筛选 `BitmapInto` 和 `bitmap window` 测试，覆盖公共压缩、展开以及内部位图窗口。
- `test-bitmap-memory`：共享 `tests/guard_pages.zig`，筛选两个整段位图操作的保护页测试。保护页支持 Linux/macOS，其他 OS 跳过。
- `test-bitmap-compile`：只编译核心测试；在 Linux/macOS 目标上还编译保护页产物并需要目标 libc。其他目标不为跳过的保护页主体引入 libc 链接要求。编译成功不是目标执行证据。

完整 `test-core`、`test-core-compile`、`test-memory` 和 `test` 保留原来的根模块、默认后端和依赖关系。构建注册集中到 [core_tests.zig](../../src/build/core_tests.zig)，不把额外入口重复加入全量门禁。ReleaseSafe/ReleaseFast x86 使用 Zig 的默认 LLVM 后端；Debug 的默认后端与显式 `-fllvm` 分别验证。

## 覆盖与实测

新增 [六个窗口测试](../../src/bitmap_window_test.zig) 以逐位累加为独立参考，覆盖全部 256 种单字节值与合法首尾组合、32 种地址偏移、64 位重叠尾字、128 字节批次门槛和多批次、逐位置单置位与零前缀、全零/全一/固定种子随机输入，以及超过 SIMD 门槛的编译期求值。测试只使用原有 `Window.checked/population/tailMask`，不依赖候选实现的内部 helper。

Zig 0.16.0、Linux x86-64（i9-13900K）上的本批验证使用 `d593c8e` 隔离工作树，仅应用本批构建、测试和文档改动。并发开发中的计数及保护页修改未进入该验证或本次提交。

| 范围 | 结果 |
|---|---|
| x86-64-v3 ReleaseSafe 完整 core + memory 回归 | 83/83，通过，包含 66 项核心和 17 项保护页测试 |
| x86-64-v3 ReleaseSafe 定向 core + memory | 16/16，通过，包含 14 项核心和 2 项保护页测试 |
| x86-64-v3 ReleaseFast 定向 core + memory | 16/16，通过 |
| baseline Debug 默认后端窗口测试 | 6/6，通过 |
| x86-64-v3 Debug 显式 LLVM 窗口测试 | 6/6，通过 |
| AArch64 Linux musl ReleaseSafe 定向交叉编译 | 3/3 构建步骤，通过，未在此命令执行目标代码 |
| Wasm32 WASI ReleaseSafe 定向交叉编译 | 2/2 构建步骤，通过，只编译核心，不引入保护页 libc |
| 大端 PowerPC64 Linux musl ReleaseSafe 窗口测试（QEMU） | 6/6，通过实际模拟执行，不作为硬件性能证据 |

[变异验证脚本](bitmap_validation/mutation_check.py) 只修改临时副本：分别破坏精确字节范围上限、首字节掩码、字节对齐尾掩码和重叠尾字移位。原版测试先通过；四份变异均触发**实际执行中的测试断言失败**，不是将编译失败误算为检出。

```text
unmodified: PASS
exact-byte-limit: REJECTED by runtime assertion
head-mask: REJECTED by runtime assertion
tail-mask: REJECTED by runtime assertion
overlapping-tail-word: REJECTED by runtime assertion
4/4 mutations rejected; checkout unchanged
```

## 复跑

```sh
# 本机正常后端与公共 API/保护页。
zig build test-bitmap test-bitmap-memory -Doptimize=ReleaseSafe -j1 --summary all

# 仅在支持 x86-64-v3 的机器运行。
zig build test-bitmap test-bitmap-memory -Doptimize=ReleaseFast -Dcpu=x86_64_v3 -j1 --summary all

# 不运行目标代码；目标执行需要另外提供原生机器或模拟器。
zig build test-bitmap-compile -Dtarget=aarch64-linux-musl -Doptimize=ReleaseSafe -j1 --summary all

# 明确使用 LLVM 检查内部窗口（不以默认 Debug 后端替代）。
zig test src/bitmap_window_test.zig -fllvm -O Debug -mcpu=x86_64_v3

# 大端模拟执行以及测试自身的变异检查。
zig test src/bitmap_window_test.zig -target powerpc64-linux-musl -O ReleaseSafe \
  --test-cmd qemu-ppc64-static --test-cmd-bin
python3 -B docs/evidence/bitmap_validation/mutation_check.py --repo .
```

## 零前缀和容量回滚的保护页补充

后续测试补充独立于任何计数优化：位图内部跨越 128/256 字节门槛，覆盖全零、混合、长零前缀后的单点及末项置位。每个场景遍历全部八个位偏移，并将源、位图和精确输出分别放在可读页的两侧；窗口外的首尾位全部置一，必须不影响有效计数。非空输出还以少一个元素的容量检查独立输出和原地输出均返回 `InsufficientCapacity`，且所有原内容保持不变。编译期测试补充大于批次门槛的全零和稀疏尾部输入。

本批在 `/tmp/opencode/zev-bitmap-release` 隔离工作树从 `fb17aa02e3e9499851e031b8f94efedec3fc63f9` 构建，**仅应用两个测试文件，不包含工作树中的位图或归约性能候选**。Zig 0.16.0、Linux x86-64、`x86_64_v3-fma-bmi-bmi2` 下：

```text
ReleaseSafe: Build Summary: 6/6 steps succeeded; 16/16 tests passed
ReleaseFast: Build Summary: 6/6 steps succeeded; 16/16 tests passed
```

两次均运行 `test-bitmap test-bitmap-memory -j1 --summary all`，核心 14 项、保护页 2 项。测试定义数没有增加；新增的是既有保护页和编译期测试内的边界场景。本批不改变生产算法，也不宣称性能提升。

## 独立候选的变异验证

`mutation_check.py --candidate /path/to/bitmap_window.zig --avx2` 可在临时副本替换候选源码；不会改动仓库。除原有四项外，还破坏第四向量合并、首个非零批的保留和标量尾部计数，要求三个错误均触发实际测试断言。当前零前缀候选共 **7/7** 变异被拒绝。此命令要求 AVX2 宿主，候选必须显式来自对应归档；没有 `--candidate` 时仍使用工作树文件。

正确性通过不代表值得采用。本候选的性能初筛和完整正负结果见 [位图零前缀拒绝记录](bitmap_zero_prefix.md)：生产库保持原实现，候选源码随证据归档独立保存。

## 长位图的公共 API 多页保护

新增 [独立 fixture](../../tests/bitmap/large_guard.zig) 和 [页映射 helper](../../tests/bitmap/guard_buffer.zig)，由原 `tests/guard_pages.zig` 导入，继续使用 `test-bitmap-memory` 门禁，不扩大已有单文件。此改进不依赖 CSA 候选准入，也不修改生产算法。

矩阵为 `u32/u64` × interior `{511,512,513,16383,16384,16385}` bytes × 全部 8 个 bit offset × tail `{0,1,7}` × 全零/全一/固定随机/稀疏跨批次 × 页首/页尾，共 **2,304 个场景、8,064 次公开 API 调用/配置**，测试对总数有断言。固定 exact bitmap extent 后推导逻辑长度，不把 bitmap 字节数当源元素数；最大源长为 **131,096 项**。tail 只取三种，页边缘也没有遍历三缓冲区的全部交叉组合，不宣称穷尽所有排列。

源、位图和目标各有独立映射，两侧页不可访问，中间根据实际元素数开放多页。所有源元素均初始化，独立逐位 oracle 校验稳定输出及高位位模式。每个场景校验：

- 独立精确容量和原地精确容量的成功输出；原地写入前缀之外与原源逐项相同。
- count 非零时，两种布局的 `count-1` 容量均原子失败，整个实际存储区不变。
- 位图及独立源不变，所有未覆盖的可写区域保留 sentinel；ignored 首尾位强制为一。
- 全零的独立目标是指向不可访问页的零长 slice，不能被读写。

在 `/tmp/opencode/zev-bitmap-large-validation-20261224-01/snapshot` 从 **`54b598d001bc4fc1101e8824fa7d0df79c838bd7`** 冻结生产源码，只添加上述两个文件和导入，未带入工作树的位图/归约候选。初始裁剪快照遗漏 `bench/workloads`，构建在 identity 收集阶段报 `FileNotFound`；补入同一 HEAD 的未修改构建依赖后验证，未修改测试或生产算法来通过门禁。

```text
ReleaseSafe / strict-v3: Build Summary: 3/3 steps succeeded; 4/4 tests passed
ReleaseFast / strict-v3: Build Summary: 3/3 steps succeeded; 4/4 tests passed
ReleaseSafe / baseline: Build Summary: 3/3 steps succeeded; 4/4 tests passed
```

四项包含原两项保护页测试、新 fixture 和其导入声明。新 fixture 每配置实际执行以上 2,304 场景；本批没有声称在 AArch64/macOS 执行这些新测试。

[变异工具](bitmap_validation/large_mutation_check.py) 在临时副本中分别让 ≥16KiB 位图多计一位、让容量错误返回前修改目标。原 fixture 通过，**2/2 变异被实际 runtime assertion 拒绝**；编译失败不计作有效拒绝。正式工具在同一冻结基线快照再次执行得到相同结果，原仓库未变。

```sh
zig build test-bitmap-memory -Doptimize=ReleaseSafe -Dcpu=x86_64_v3-fma-bmi-bmi2 -j1 --summary all
zig build test-bitmap-memory -Doptimize=ReleaseFast -Dcpu=x86_64_v3-fma-bmi-bmi2 -j1 --summary all
zig build test-bitmap-memory -Doptimize=ReleaseSafe -Dcpu=baseline -j1 --summary all
# Linux x86-64 AVX2 宿主；只改临时副本。
python3 -B docs/evidence/bitmap_validation/large_mutation_check.py --repo . --temp-dir /tmp/opencode
```

## 充足容量不授权后缀写入

单遍压缩探索暴露了测试范围缺口，补充两项**不依赖候选准入**的门禁：

- `src/bitmap_compress_tests.zig` 的既有逐位 oracle 现在对每个输入执行精确 count、n、n+1 三种容量的独立/原地调用，每次恢复源并按字节比较整个缓冲区。十种公开元素类型、NaN payload 和负零后缀继续覆盖，不只测试精确容量的原地路径。
- [只读后缀 fixture](../../tests/bitmap/readonly_suffix.zig) 将 `dst[count..]` 所在页设为**可读、不可写**，但公开 slice 仍有 n 或 n+13 容量。原地调用需要读取这些源元素，所以不把它们设为不可读。零 count 时整个声明目标都不可写；非零 count 的最后一项紧邻只读页。

新 fixture 每配置 **4,992 次调用**，总数有断言：u32/u64 × 13 个 count × 全部 8 个 bit offset × 首部/尾部/均匀分布三个选择模式 × 独立源和位图的页首/页尾 × 两容量 × 独立/原地。count 为 `0,1,3,4,7,8,9,31,32,33,page_elements-1,page_elements,page_elements+1`，覆盖向量与页边界；rows 为 `max(65,2*count+33)`，每次始终有未写后缀。ignored 位强制置一，独立逐位 oracle、源、位图、目标所有可读内容及前哨兵同时核对。

值比较不能发现“先写后恢复”或“写回原值”。[变异检查](bitmap_validation/suffix_mutation_check.py) 分别在零输出、非零输出的第一个后缀元素加入 volatile 同值写入：**编译均成功，2/2 被执行中的保护故障拒绝**（Zig 信号处理器最终 exit=-6）。不把编译失败、任意非零退出或无关崩溃算成有效拒绝，运行时日志须含本 fixture 名和内存故障。工具只改临时副本，禁用 core dump，可用 `--log-dir` 保存完整编译与执行命令/输出。

隔离快照 `/tmp/opencode/zev-bitmap-suffix-validation-20261224-01/snapshot` 固定生产基线 **`d69dba0380c83792e68796b1356e175a501b59c7`**，仅覆盖上述测试和导入，没有 dirty Window/reduce 或单遍候选。Zig 0.16.0 / Linux x86-64：

```text
ReleaseSafe / x86_64_v3-fma-bmi-bmi2: 6/6 steps; 19/19 tests passed
ReleaseFast / x86_64_v3-fma-bmi-bmi2: 6/6 steps; 19/19 tests passed
ReleaseSafe / baseline:             6/6 steps; 19/19 tests passed
ReleaseFast / baseline:             6/6 steps; 19/19 tests passed
unmodified: PASS (4,992 calls)
zero-output-store: REJECTED by protection fault (exit -6)
nonzero-output-suffix-store: REJECTED by protection fault (exit -6)
```

每配置运行 `zig build test-bitmap test-bitmap-memory -Doptimize=<mode> -Dcpu=<cpu> -j1 --summary all`，核心 14 项、保护页 5 项。新 fixture 在本批未于 macOS/AArch64 执行；不宣称生产性能改变。

```sh
python3 -B docs/evidence/bitmap_validation/suffix_mutation_check.py --repo . --temp-dir /tmp/opencode
```
