# Wasm 分模块交付与实际执行

本批覆盖设计 §5/§7.1 的 scalar 与 simd128 分别产出、宿主在实例化前选择，以及 Wasm 原语的行为验证。工具是 Wasmtime 52.0.0；结果是引擎行为证据，不是硬件吞吐证据。

`test-wasm-compile` 生成两个独立 WASI 模块；`wasm-artifacts` 安装它们。`test-wasm` 自动执行三种情况：

- scalar 模块在禁用 SIMD/relaxed-SIMD 的引擎中运行全部 21 项测试。
- simd128 模块在启用 SIMD 的引擎中运行全部 21 项测试。
- simd128 模块在禁用 SIMD 的引擎中于验证阶段拒绝，明确报告 `SIMD support is not enabled`。

Debug、ReleaseSafe、ReleaseFast 均通过上述三种情况，本机核心测试也全部通过。完整引擎输出和模块摘要见 [wasm_modules.json](wasm_modules.json)。这证明模块内的 runtime 分支不能替代宿主选择。

## SIMD 正确性修复

第一次真实 SIMD 执行发现 `u8` 四 lane 逻辑右移把 `255 >> 1` 算成 255。直接提升再截断被 LLVM 重新窄化，仍得到错误；带检查的窄向量转换还触发 LLVM selection failure。

现在对 Wasm 的 8/16 位元素显式提升至 32 位、将原始位对齐到高端，再按 padding+count 移位并截取结果。无符号路径零扩展，有符号路径保持符号扩展。旋转复用同一个正确的逻辑右移；其他架构的向量实现保留。

整数测试覆盖八种类型、全部 1/2/4/8/16/32/64 宽度、最高位、全真、邻近边界和所有合法移位量。每个类型/宽度组合独立执行，避免 Debug 将所有组合展开到一个函数而超过引擎的 locals 上限。没有删掉失败输入或降低测试覆盖。

```sh
zig build test-wasm -Dwasm-runner=/path/to/wasmtime -Doptimize=Debug -j1 --summary all
zig build test-wasm -Dwasm-runner=/path/to/wasmtime -Doptimize=ReleaseSafe -j1 --summary all
zig build test-wasm -Dwasm-runner=/path/to/wasmtime -Doptimize=ReleaseFast -j1 --summary all
```

真实浏览器宿主及可伸缩 SVE/RVV 专用后端仍分别验证；本批不把它们计为已执行。
