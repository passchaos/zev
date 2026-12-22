# RISC-V 单 lane 窄整数右移

CI [50929434624](https://github.com/passchaos/zev/actions/runs/50929434624) 的公开注释将失败定位到 `extended high products and averages` 的 `averageCeil` 标量参考断言，期望 128、实际 0。此前“浮点归约附近”的定位来自不完整注释，不能作为根因；新注释已纠正这一点。

原版 Zig 0.16 Debug 的最小 RISC-V 单 lane u8 入口中，移位前执行 `slli 56 / srai 56`，把无符号高位扩展为符号位，然后再逻辑右移。它会让最大字节的逻辑移位低八位保持 255，并使相关平均值在回绕后变成 0。ReleaseSafe 的优化组合可能避免该形式，不能据此替代 Debug 验证。

可移植右移和旋转内部逻辑右移现将 RISC-V 子字宽 lane 明确提升到 32 位、左对齐，再按目标符号性右移，与已有 Wasm 路径使用同一精确契约。它没有修改编译器、改动平均值公式或降低测试期望。修正后的 Debug 最小入口使用 32 位 `srlw`，避免原来的符号扩展路径。

新增单 lane u8/u16 最大值的移位、向下/向上平均值回归。本机 Debug 扩展 7/7 测试通过，RISC-V Debug 编译 2/2 步骤通过；原有宽度、边界、穷举及浮点测试继续保留。新的 RISC-V 实际 QEMU 执行仍等待 CI，编译和代码生成证据不计为目标执行通过。

后续 [31b8c49 CI](https://github.com/passchaos/zev/actions/runs/50934076019) 在 RISC-V 的同一差分测试中暴露另一处 32 位边界：`averageFloor` 期望 2147483647，实际 4294967295。完整公开失败注释保存在 [riscv_word_shift/validation.json](riscv_word_shift/validation.json)。它不能计为原修复的完整目标执行通过。

新的独立最小入口确认：RV64 ABI 的 u32 参数可按符号扩展到 64 位，单 lane 向量路径却生成全寄存器 `srli`；独立标量路径生成 `srliw`。例如 0xffffffff 经符号扩展后右移一位，再截为 u32，就会错误地保持 0xffffffff。现在 RISC-V 中小于 64 位的元素先对齐到 64 位寄存器；Wasm 继续对齐到 32 位。移位与旋转共用同一显式带符号的实现。修正后的单 lane u32 入口和平均值入口生成 `srliw`，i32 生成 `sraiw`，见归档的 [before-functions.s](riscv_word_shift/before-functions.s)、[after-functions.s](riscv_word_shift/after-functions.s) 与 [proof.zig](riscv_word_shift/proof.zig)。

回归现覆盖 u8/u16/u32/u64 最大值，以及八种整数类型、1/4/16 lane、全部合法移位量、边界位模式和左右旋转的独立标量参考。平均值差分失败同时报告类型、宽度、输入和 lane。本机 Debug/ReleaseSafe 均为 8/8 扩展测试通过，RISC-V Debug 扩展编译 2/2 步骤通过；Wasm Debug scalar/SIMD 各实际执行 8 个测试通过，禁用 SIMD 时也正确拒绝 SIMD 模块，见 [wasm_execution.json](riscv_word_shift/wasm_execution.json)。

[4bec03b CI](https://github.com/passchaos/zev/actions/runs/50936491367) 的 Linux 完整任务现已通过，包括 `test-qemu` 以默认 Debug 优化等级实际执行 AArch64 和 RISC-V 核心测试。RISC-V 中的整数平均值与全部移位量/旋转回归已实际通过，见 [ci.json](riscv_word_shift/ci.json)。该结果关闭本次 RISC-V 数值缺陷的执行验证，不计为硬件吞吐，也不代替完整设计验收。
