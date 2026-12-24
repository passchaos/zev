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
