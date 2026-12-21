# 原语与直接 ISA 接口

`Block(T, width).V` 是 Zig 原生向量，普通运算继续使用 Zig 的 `+%`、`+|`、`&` 等运算符。本页记录额外原语的语义与实现方式。可移植原语保证同一契约；具体是否使用单条硬件指令，取决于编译目标及最终反汇编。

## 可移植原语

| 接口 | 契约 | 当前实现 |
|---|---|---|
| popCount、clz、ctz | 每 lane 位计数；零输入 clz/ctz 返回元素位宽 | Zig builtin |
| byteSwap、bitReverse | 每 lane 重排字节或位，保留全部位 | Zig builtin |
| shiftLeft、shiftRight | 移位量类型限定在元素位宽内；有符号右移为算术右移 | Zig 向量移位 |
| rotateLeft、rotateRight | 按元素位宽旋转，无符号位语义，零旋转保持原值 | 向量移位与 OR |
| saturatingAdd、saturatingSub、saturatingAbs | 饱和整数运算；最小负数的绝对值为最大正数 | Zig 饱和运算与 select |
| widen、wideningMul、pairwiseWideningAdd | 保持整数符号性；乘法至少双宽；相邻两元素加到更宽结果 | 显式提升与运算 |
| narrowSat、narrowWrap、bitReinterpret | 分别饱和、保留低位、保留完整位模式 | 可移植组合与 builtin |
| fusedMulAdd | 明确单次舍入，区别于普通乘加 | @mulAdd |
| sqrt、floor、ceil、trunc、round | Zig 数值语义；round 的中点远离零 | Zig builtin |
| minNumber、maxNumber | 忽略单个 NaN，两个 NaN 返回规范 quiet NaN；零并列时 min 取负零、max 取正零 | 比较、位操作与 select |
| shuffle | 编译期 lane 索引，越界为编译错误 | @shuffle |
| interleaveLow/High、deinterleaveEven/Odd | 按逻辑 lane 交织与反交织，支持单 lane | @shuffle |
| compress、expand | 稳定压缩到低 lane，再按 mask 展开；保留 NaN payload 与符号零 | 逐 lane 可移植实现 |
| compressStore、gather、scatter | 精确写入、失活 lane 不访问地址、重复下标按 lane 升序提交 | 逐 lane 可移植实现 |

mask 的 `andWith/orWith/xorWith/invert` 表达布尔代数。`select` 对值进行选择，不短路计算，不代替掩码访存。

## 直接 ISA 接口

```zig
const z = @import("zev");

// 在独立编译的 x86_64+pclmul 内核对象里：
const product = z.intrinsics.x86.carrylessMul(a, b, 0, 1);

// 在独立编译的 aarch64+dotprod 内核对象里：
const unsigned_dot = z.intrinsics.aarch64.dotU8(acc, bytes_a, bytes_b);
const signed_dot = z.intrinsics.aarch64.dotI8(signed_acc, signed_a, signed_b);
const byte_sum = z.intrinsics.aarch64.sumU8(bytes); // @Vector(16,u8) -> u16
```

`carrylessMul` 接收两个 `@Vector(2,u64)`，用两个编译期 lane 选择参数返回完整 128-bit 多项式乘积，直接发出 PCLMULQDQ。`dotU8/dotI8` 每四个字节的乘积累加到一个 32-bit lane，按整数回绕语义分别发出 UDOT/SDOT。

`sumU8` 接收十六个无符号字节，返回完整的 `u16` 和（0..4080）。它使用基线 NEON 的 UADDLV，并由编译器将结果传出到标量寄存器；不回绕、不饱和，不改变浮点控制状态。缺少 AArch64/NEON 的编译目标会被拒绝。文本计数样例用它累加 0/1 判定值，通用 `Mask.count` 继续保持可被编译器折叠的实现。

函数检查**当前编译对象**的架构和必需特性。缺失特性是编译错误，不退到另一种算法。编译目标准入不证明运行机器具有该能力；通用发行程序须通过真实硬件探测和生成计划选择对象。运行时计划已实现，可以将直接接口放在专用入口中，用 `cases` 注册对应档位；基线入口必须提供满足同一契约的实现。

这些接口采用 Zig 编译器自身的 inline assembly，不需要外部 C/C++ 依赖。原语与直接指令的测试分开：`test-core` 验证可移植语义，`test-intrinsics` 仅执行当前编译目标支持的直接指令，`test-intrinsics-negative` 验证无相应特性的 baseline 对象会拒绝它们。未执行的 ISA 单独记录，不计为硬件验证通过。

当前 [验证证据](evidence/core_intrinsics.md) 确认了 AArch64 的真实执行，以及 AArch64/x86 的实际指令。x86 PCLMUL 的硬件差分测试尚未运行。
