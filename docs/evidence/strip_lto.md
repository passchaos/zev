# 裁剪产物与消费者 LTO

本批验证设计 §4.3/§7.1 的裁剪与 LTO 边界。使用原版 Zig 0.16.0，不修改编译器。

## 裁剪后的指令审计

先完成一次普通链接，保留未裁剪产物作为符号文件，再用系统 strip/LLVM strip 生成交付文件。`auditKernelGroupsWithOptions` 将交付文件和同次链接的符号文件一起交给审计器。

审计器支持 little-endian ELF64 和 Mach-O64。它先核对架构、入口、所有运行时 section 的名称、地址、大小、属性与完整内容，包括零初始化区域的布局；另核对 ELF 加载段的完整字节（包含 section 外的填充）以及 Mach-O 的加载权限、依赖、重定位和绑定数据。只有这些都一致，才允许使用符号文件中的函数名和调用图；最终文件仍单独核对内核组身份并记录 SHA-256。裁剪后丢失符号不会使 ISA 检查变成跳过。

macOS strip 会删除内部导出记录并重排导出树。审计按符号核对保留记录的 flags/目标地址，接受内部记录的删除，拒绝新增或改变目标；代码和数据仍须全部相同。这一接口用于静态链接可执行文件，不承诺裁剪前后的动态库 FFI 导出集合一致。

17 项伴随文件测试涵盖移除调试内容、改变代码及填充、改变常量数据、改变地址/入口/加载权限、导出树重排与增删改、截断和未知格式。全部通过。既有 10 项 ISA/探测守卫自检也通过。

每个静态库保持独立 namespace，消费程序比较 8320 组输入并核对不同 build_id。AArch64 macOS 的 Debug、ReleaseSafe、ReleaseFast 裁剪文件均真实执行且多组最终审计通过。

## LTO 边界

额外 ISA 对象和基线身份对象明确使用 `lto = .none`，输出本机对象格式。消费者可以在 ELF 链接中启用 full/thin LTO；高档对象通过 C ABI 和强符号进入链接，不以 bitcode 进入消费者 LTO。

两份静态库、裁剪文件和最终指令审计的矩阵：

| 目标 | 优化 | 消费者 LTO | 执行 | 指令审计 |
|---|---|---|---|---|
| AArch64 macOS | Debug / ReleaseSafe / ReleaseFast | none | 本机通过，每档 8320 输入 | 通过 |
| x86_64 Linux musl | ReleaseSafe | none | not_run | 通过 |
| x86_64 Linux musl | ReleaseFast | full / thin | not_run | 通过 |
| AArch64 Linux musl | ReleaseFast | full / thin | not_run | 通过 |

原版 Zig 0.16 的 Mach-O LTO 有明确工具链限制：默认链接报 `LTO requires using LLD`，显式 `use_lld = true` 后报 `using LLD to link macho files is unsupported`。这两次失败保留为负证据，macOS 不计为 LTO 通过。CI 只在 Linux 执行 full/thin LTO，macOS 继续执行无 LTO 的裁剪程序。

完整收据归档在 [strip_lto_audit.json](strip_lto_audit.json)，包含组身份、对象摘要、最终文件摘要、加载布局摘要、全部目标特性和探测守卫结果。Linux 行是交叉链接证据，执行状态保持 `not_run`。

## 复现

```sh
zig build test-kernels-static-strip -Doptimize=Debug -j1 --summary all
zig build test-kernels-static-strip -Doptimize=ReleaseSafe -j1 --summary all
zig build test-kernels-static-strip -Doptimize=ReleaseFast -j1 --summary all
zig build test-kernels-static-strip -Doptimize=ReleaseFast -Dkernel-lto=full -j1 --summary all # Linux
zig build test-kernels-static-strip -Doptimize=ReleaseFast -Dkernel-lto=thin -j1 --summary all # Linux
python3 tools/test_symbol_companion.py
python3 tools/test_instruction_audit.py
```

交叉验证使用 `test-kernels-static-strip-audit`，并通过 `-Dtarget`、`-Dcpu=baseline` 和 `-Dkernel-strip=/path/to/llvm-strip` 指定目标及裁剪工具。审计 Python 必须安装 `tools/requirements-audit.txt`；可用 `-Daudit-python=/path/to/python` 指定。

本批不提供 Linux 硬件执行或性能成绩。真实负载、第三方同契约对照、校准和剩余平台仍按完整设计清单推进。
