# 位图校验复审：回滚测试与被拒绝的重构

本轮基线为 `adf6a48`。没有改变 `expandBitmapInto` / `compressBitmapInto` 的公开契约、实现或 runtime 默认策略。

## 保留的测试

`src/bitmap_expand_tests.zig` 新增逐位独立计数的错误回滚检查。覆盖 15 个长度（1–1033，包括 64-bit 读取与重叠尾字附近）、8 个起始位偏移，以及单命中、单缺失和确定性混合三种位图。窗口外的位故意置一，输入长度分别声称为零、输出长度、真实置位数减一和加一；仅在声称值错误时调用，要求返回 `LengthMismatch` 且整个目标和两侧哨兵不变。

这补充了已有的合法展开、原地展开、十种元素的逐位保持、保护页和编译期测试，不替代它们。

最终代码在本机 Linux x86-64、原版 Zig 0.16.0 上执行：

```sh
zig build test-bitmap test-bitmap-memory -Doptimize=Debug -j1 --summary all
zig build test-bitmap test-bitmap-memory -Doptimize=ReleaseSafe -j1 --summary all
zig build test-bitmap test-bitmap-memory -Doptimize=ReleaseFast -j1 --summary all
```

每档均为 **6/6 构建步骤、20/20 测试通过**（15 项核心位图测试和 5 项保护页测试）。其他目标本轮未执行。

## 未保留的实现候选

候选将展开中的范围检查和通用置位计数复用 `bitmap_window.zig`，保留全空/全满的快速扫描。它通过了 ReleaseSafe 的同一组测试，但改变了 LLVM 的内联选择：两种展开入口的后向执行函数由独立函数变成内联。

同一 `u32/u64` C ABI 探针对象的 `size` 总 text（含只读常量）从 10,696 缩到 10,179 字节，减少 4.83%。**这只是该探针对象的体积，不是库或最终应用体积，也不是吞吐收益。**

随后将旧、新对象链接到同一非 PIE 程序，在 CPU 6 上进行短筛选：2 种元素宽度 × 5 个长度 × 3 种密度 × 2 个位偏移，共 60 条形状；每进程五轮，交替测量顺序，两次独立进程。旧/新耗时比的形状几何平均分别为 1.000006 和 1.003330，但有 **10 条形状在两次都低于 0.97**，包括若干短输入。因此撤回该重构，未用对象缩小或平均持平绕过退化检查。

这是合成输入、单核、无置信区间的候选拒绝筛选，**不是严格性能准入、行业对照、真实业务端到端收益或跨微架构结论**。探针使用 Linux x86-64 C ABI，驱动统一将 fill 槽声明为 64-bit，而 u32 入口读取其低 32-bit；复跑只限这一 ABI，不作为可移植标量 ABI 验证。没有据此修改 `prefer_from` 或提升额外 ISA 的默认档位。

[原始两进程记录、前后源码、探针、驱动、环境与复跑脚本](archives.md) (`bitmap_validation_screen.tar.gz`)。解压后，设置 `ZEV` 为包含基线提交的仓库路径、`ZIG` 为 Zig 0.16.0 路径，运行 `./run.sh`；需要支持 x86-64-v3 的 Linux 主机以及 `cc`、`objcopy`、`size` 和 `taskset`。`CPU` 默认为 6，可按机器允许的 CPU 集合修改。
