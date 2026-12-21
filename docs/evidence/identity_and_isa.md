# 构建身份与指令审计

本批在 Zig 0.16.0 上实现 `build_id`，并对 AArch64 macOS 与 x86_64 Linux 产物执行对象和最终链接指令审计。具体摘要与计数见 [identity_instruction_audit.json](identity_instruction_audit.json)。x86 产物为交叉编译，未在本机执行。

## 构建身份

`build_id` 使用 SHA-256，覆盖规范计划配置、内核主文件、导入图内普通源码目录的源码文件，以及基线和全部额外对象的实际摘要。基线对象仅用于身份验证，不重复链接进程序。指令审计另外记录最终可执行文件 SHA-256 和真实链接选项，使运行时报告中的 ID 能关联到被检查的产物。

生成模块提供 `build_id`、`object_ids`，`Plan.explain` 带上相同 ID。对象摘要包含实际编译的传递依赖；源码扫描不解析 Zig 文本，缓存目录和非源码文件不进入扫描。生成源码的主文件与对象内容仍由构建依赖直接跟踪。

外部包验证通过：

- 重复同一构建，ID 保持相同。
- 仅修改 `prefer_from`，ID 改变，基线与额外内核对象保持 cached。
- 修改导入依赖源码，ID 改变。
- 移除对象仍因强符号缺失而链接失败。

## 指令检查

x86 使用 iced-x86 1.21.0 的完整编码和 CPUID 元数据，检查 BMI、POPCNT、AVX/AVX2 和 AVX-512 子集；不以寄存器宽度代替指令需求。ARM 使用 LLVM/Clang 集成汇编器在声明的特性集合下检查每条指令，未知编码和数据指令保留为 unverified。

最终函数按 ABI 入口、静态调用图、对象符号和规范化编码/寄存器序列确定归属。对象内通过函数表调用的辅助函数也参与检查。基线可达函数仍按基线检查，额外 ABI 入口形成独立边界。

XGETBV 仅在隔离的 `readXcr0` 中允许。`readXcr0IfEnabled` 自行读取真实 CPUID，并检查 XSAVE、OSXSAVE、AVX。审计器对实际二进制执行符号化寄存器/栈值和分支检查，确认所有通向 XGETBV 的路径包含三个必需位；不豁免整个探测器。

当前通过的 ReleaseSafe 审计包括：

| 产物 | 基线指令 | 额外对象/可达函数指令 | XGETBV |
|---|---:|---:|---|
| AArch64 native direct | 68,996 | 无 | 无 |
| AArch64 baseline + I8MM | 70,481 | 42,919 | 无 |
| x86 baseline + v3 | 97,501 | 52,168 | 1 条，1 个已证明守卫的入口 |

指令数量包含各审计范围内的辅助函数；范围可重叠，不能相加作为产物总数。摘要是当次实际产物的标识，不作为性能成绩。

10 项审计器测试通过，包括 VPOPCNTDQ 不由普通 v4 授权、标量 BMI/POPCNT、真实/伪造 CPUID 位、缺少 AVX 守卫及优化后的 NOT/TEST 守卫。完整审计管线还对实际 v3 对象移除 AVX2 声明，确认低报被拒绝并写入报告。

## 使用

```sh
python3 -m pip install -r tools/requirements-audit.txt
python3 tools/test_instruction_audit.py
zig build test-kernels-audit -Doptimize=ReleaseSafe -j1 --summary all
zig build test-kernels-audit -Dtarget=x86_64-linux-musl -Dcpu=baseline -Doptimize=ReleaseSafe -j1 --summary all
```

消费方可以用 `zev.auditKernels(b, exe, text)` 将审计加入构建步骤。Python/iced-x86/Clang 仅为审计工具依赖；普通 `addKernels` 使用原版 Zig 构建时工具计算身份，运行时没有这些依赖。

## 未完成范围

静态库多实例、其他平台实际执行、完整优化/裁剪/LTO 矩阵、全部档位与原因来源、真实消费方性能对照仍在推进。当前审计不证明任意用户手工构造的函数指针或动态库的指令需求。

此外修正了发布工具的 Windows 参数迭代方式，两个工具的 x86_64 Windows ReleaseSafe 交叉编译通过。此前远端 Windows CI 在发布标签检查步骤失败；修复后的 CI 需要新推送验证。
