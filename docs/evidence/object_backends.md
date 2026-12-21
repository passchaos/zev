# 独立对象后端与实际编译器报告

设计 §4.3 要求对象配置包含编译后端，§6 要求解释报告关联实际后端。此前 `addKernels` 无法显式选择后端，Debug 专用对象因而不能使用需要原版 LLVM 的 x86 packed 接口；解释也没有后端字段。

`KernelOptions.object_backend` 现在接受 `.default`、`.llvm`、`.self_hosted`，分别使用 Zig 默认、明确启用 LLVM、明确关闭 LLVM。它只作用于独立专用对象，基线仍在消费程序中编译。选择写入 `Manifest.object_backend`、注册指纹及构建身份；同名不同配置要求不同命名空间，源码/目标/后端相同时仍由 Zig 复用对象。

每个专用对象导出其自身 `builtin.zig_backend` 的只读整数。生成模块的 `backendFor(profile)` 读取该数据，基线则读取消费程序的后端，未构建档位返回 `not_built`。读取元数据不执行专用机器码，因此可以在该档位不可用时检查；它也不授权调用该档位。`explain.backend` 使用实际被选择对象的值，JSON 还输出 `zig_version`。这些数据不增加 Plan 的字段、不进入热点调用、不引入探测或可变全局状态。

## 本机验证

[object_backends/checks.json](object_backends/checks.json) 保存四次原版 Zig 0.16 Debug 验证：LLVM、自托管、相同自托管配置重复、默认后端。AArch64 本机实际选择 arm_i8mm；LLVM 对象返回 `stage2_llvm`，自托管对象返回 `stage2_aarch64`，默认对象返回 `stage2_llvm`。源码相同，只改变对象后端配置。

切换 LLVM/自托管改变 `manifest_id` 与 `build_id`；重复自托管配置身份不变并复用全部对象。另一个保持 LLVM 配置的 packed 组在四次运行中保持同一身份。元数据函数的实际返回值和导出只读数据相符，强制基线时返回消费程序的后端。

packed 组通过普通切片 ABI 调用真实 PSHUFB/TBL 入口，与可移植基线对照 8 个起始偏移 × 66 个长度，共 528 个输入；检查实际入口计数及输出前后哨兵。它保留同一数值契约，不以元数据示例代替应用算法验证。

ReleaseSafe 的双组对象/最终 ISA 审计、现有内核消费者及纯选择器共 44/44 步骤通过，17 个测试通过、1 个 direct 模式测试跳过。Debug 混合后端的对象及最终程序审计 23/23 步骤通过。裁剪后的 Debug 程序仍实际返回自托管/LLVM 后端和正确输出，并通过同链接符号伴随文件审计；见 [native-debug-isa.json](object_backends/native-debug-isa.json) 和 [native-debug-stripped-isa.json](object_backends/native-debug-stripped-isa.json)。

独立外部包验证继续通过：相同注册复用、只改变性能分界不重编对象、依赖变更改变身份、缺对象链接失败，以及新增的同名不同后端配置拒绝。x86 ReleaseSafe 编译/ISA 与 Huffman 单版本回归记录见 [regressions.json](object_backends/regressions.json)；x86 交叉编译不计为本机硬件执行。

## 严格 x86 Debug 审计的边界

原版 Zig 自托管 x86 的 ELF 在函数间保留链接器分配字节，并将绝对指针跳转表放在函数尾部。新的解码器使用真实 ELF 函数范围，只在机器控制流不会落入填充时排除它；表项必须指向已解码代码边界，且检查所有表目标和直接分支。不可返回的调用由机器返回路径的固定点证明，未知调用保持保守。可重定位对象以 section/address 保留独立坐标，避免 .text 与 .text.unlikely 的零地址重叠。函数内部未知编码、表内跳转、指令被符号边界切断和错误重定位均继续拒绝，15 个正负例通过。

自托管 `__lazy_code_` 可能是 executable 节内的 OBJECT 符号；解码器只选择 executable 节并解码这类真实代码，非 executable 数据不进入 ISA 验证。该处理移除了错误解码，却进一步发现原版 `compiler_rt` 的 TZCNT 超出严格 baseline 声明。Debug 的默认/LLVM 消费产物都被拒绝，记录见 [x86-debug-self-hosted-rejected.json](object_backends/x86-debug-self-hosted-rejected.json)。本批没有豁免 BMI 检查、修改编译器或将拒绝计为通过；Debug 的完整 x86 基线准入仍是未完成要求。

CPU 选择、作用域匹配和 sealed Host 没有因后端设置而放宽，十二项现有分派测试继续通过。新 CI 接入真实对象后端与 packed 入口验证，并在 Linux 另外运行自托管/LLVM 共存；该提交的实际 CI 仍待确认。完整设计中的线程状态、SVE/RVV、剩余平台矩阵及性能准入继续保留，不据本批检查宣称完成。

```zig
const text = zev.addKernels(b, dep, .{
    .name = "text",
    .source = b.path("kernels.zig"),
    .target = target,
    .optimize = .Debug,
    .object_backend = .llvm,
}, api);
```
