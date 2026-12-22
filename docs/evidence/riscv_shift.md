# RISC-V 单 lane 子字宽右移

CI [50929434624](https://github.com/passchaos/zev/actions/runs/50929434624) 的公开注释将失败定位到 `extended high products and averages` 的 `averageCeil` 标量参考断言，期望 128、实际 0。此前“浮点归约附近”的定位来自不完整注释，不能作为根因；新注释已纠正这一点。

原版 Zig 0.16 Debug 的最小 RISC-V 单 lane u8 入口中，移位前执行 `slli 56 / srai 56`，把无符号高位扩展为符号位，然后再逻辑右移。它会让最大字节的逻辑移位低八位保持 255，并使相关平均值在回绕后变成 0。ReleaseSafe 的优化组合可能避免该形式，不能据此替代 Debug 验证。

可移植右移和旋转内部逻辑右移现将 RISC-V 子字宽 lane 明确提升到 32 位、左对齐，再按目标符号性右移，与已有 Wasm 路径使用同一精确契约。它没有修改编译器、改动平均值公式或降低测试期望。修正后的 Debug 最小入口使用 32 位 `srlw`，避免原来的符号扩展路径。

新增单 lane u8/u16 最大值的移位、向下/向上平均值回归。本机 Debug 扩展 7/7 测试通过，RISC-V Debug 编译 2/2 步骤通过；原有宽度、边界、穷举及浮点测试继续保留。新的 RISC-V 实际 QEMU 执行仍等待 CI，编译和代码生成证据不计为目标执行通过。
