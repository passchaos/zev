# 查表、整数与数值转换扩展

本批参考 [Fearless SIMD a0fac979](https://github.com/linebender/fearless_simd/tree/a0fac979d4c859921e0b337496445494cc1167a6) 的 `swizzle_dyn_precise`、拼接查表、`round_ties_even` 和精确转换契约。Zev 继续使用原生 Zig 向量和独立目标对象，没有增加运行时 token 或外部 C/Rust 依赖。

## 接口与消费方

新增八个 `Block` 操作：`tableLookup`、`tableLookup2`、`mulHigh`、`averageFloor`、`averageCeil`、`roundTiesEven`、`intToFloat`、`floatToIntSat`。新增六个直接 ISA 接口：x86 `shuffleBytes`、`mulHighU16`、`mulHighI16`、`averageU8`、`averageU16`，以及 AArch64 `tableLookup`。

查表限于 u8 元素，覆盖整个逻辑向量，全部越界索引产生零。拼接顺序为 a 后接 b。16-byte NEON 对象用 TBL，16-byte SSSE3/LLVM 对象清理索引后用 PSHUFB；其他宽度或后端逐 lane 取值。原始 PSHUFB 接口保留硬件的低四位索引及 bit 7 清零契约，16..127 会映射回 0..15。

整数乘法返回完整双宽乘积的高半部，有符号结果向负无穷取整；平均值支持全部整数类型，并在边界保持无溢出的精确结果。64-bit 高位乘法使用内部 128-bit 运算，编译器可能逐 lane 展开。没有单条指令或吞吐承诺。

取偶数舍入保留 NaN 位模式、符号零、无穷及已无小数位的大数。浮点到整数先向零截断，再饱和；NaN 为零、无穷饱和。转换前用精确的排他二次幂上界屏蔽无效 lane，覆盖 f32/i32 与 f64/i64 最大整数向上舍入的问题。整数到浮点使用 Zig 的数值转换语义，保持 lane 数。

[examples/intrinsics.zig](../../examples/intrinsics.zig) 提供四个普通切片消费内核：十六进制编码、Q0.16 图像增益混合、PCM i16 到 f32、灰度浮点到 u8 量化。测试对照独立标量结果，覆盖空输入、偏移、全部尾长及输出哨兵。ICUZ UTF 转换控制表和 Xun PCM 模块作为需求参考；未改变相邻项目的生产依赖。

## 原版编译器与后端

全部验证使用未修改的 Zig 0.16.0。自托管 x86 Debug 后端对 packed 汇编操作数产生 `InvalidInstruction`，原始 PAVGW 失败保存于 [x86_debug_self_hosted_failure.txt](intrinsics_extension/x86_debug_self_hosted_failure.txt)。本批直接 packed 接口明确要求原版 LLVM 后端，缺少该后端会在编译期给出 `-fllvm` 提示；特性错误仍优先报告。独立构建步骤可用 `use_llvm = true`。

`test-intrinsics` 的 x86 产物明确选择 LLVM，Debug 仍保持 Debug 优化等级。可移植操作使用默认后端，自托管 x86 的字节查表走逐 lane 实现。这是后端适配边界，直接接口保持实际指令，不修改编译器、不以标量替换直接指令。

## 验证记录

完整命令、输出与退出码见 [intrinsics_extension/checks.json](intrinsics_extension/checks.json)。

| 检查 | 结果 | 证据范围 |
|---|---|---|
| AArch64 ReleaseSafe：扩展、消费、ISA、编译负例 | 59/59 步骤，14 个测试通过，3 个 x86 测试跳过 | 本机实际执行及架构/元素/后端编译拒绝 |
| AArch64 Debug：扩展与消费 | 6/6 步骤，8/8 测试通过 | 本机默认后端实际执行 |
| x86_64 Linux ReleaseSafe | 7/7 步骤 | 扩展、消费与直接指令编译；未在本机执行 |
| x86_64 Linux Debug | 7/7 步骤 | 可移植部分为默认后端，直接指令为原版 LLVM；未在本机执行 |
| Wasm SIMD128 | 5/5 编译步骤，6/6 实际测试通过 | Wasmtime 52 执行 |
| Wasm scalar | 3/3 编译步骤，6/6 实际测试通过 | Wasmtime 52，禁用 SIMD 与 relaxed SIMD 执行 |

语义验证遍历 1/2/4/8/16/32/64 个逻辑 lane；查表逐一覆盖全部 256 种字节索引，8 位有符号/无符号整数穷举全部 65,536 个操作数对。更宽整数对照双宽标量运算，覆盖边界与确定性随机输入。浮点检查中点和两侧相邻值、正负零、次正规数、quiet/signaling NaN payload、无穷以及 8..64-bit 整数转换的精确上界。

[instructions.json](intrinsics_extension/instructions.json) 记录实际产物摘要及反汇编结果：本机 AArch64 产物有 TBL，x86 Debug/ReleaseSafe 产物有 PSHUFB、PMULHUW、PMULHW、PAVGB、PAVGW。它证明指令存在，不代替整个部署程序的 ISA 隔离审计。Wasm 的真实运行输出与摘要见 [wasm_execution.json](intrinsics_extension/wasm_execution.json)。

CI 在三个平台增加 native 扩展与切片消费验证。后续 [31b8c49 CI](https://github.com/passchaos/zev/actions/runs/50934076019) 的 Linux native 扩展步骤通过；528 组 packed 实际输入命中 x86_v3，后端为 `stage2_llvm`，LLVM 与自托管对象共存步骤也通过，见 [ci.json](intrinsics_extension/ci.json)。RISC-V 新发现的单 lane 窄整数移位问题及后续修复另见 [riscv_shift.md](riscv_shift.md)。本批没有性能测量、默认策略提升或完整设计完成声明。

```sh
zig build test-ops-extension test-intrinsics-examples -Doptimize=ReleaseSafe -j1
zig build test-intrinsics test-intrinsics-negative test-ops-extension-negative -Doptimize=ReleaseSafe -j1
zig build test-ops-extension-compile test-intrinsics-examples-compile intrinsics-artifact \
  -Dtarget=x86_64-linux-musl -Dcpu=x86_64_v3 -Doptimize=Debug -j1
```
