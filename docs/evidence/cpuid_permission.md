# Linux x86：CPUID 线程许可守卫

本轮修复 `src/dispatch/x86_probe.zig` 的真实探测边界，不改变默认性能策略，也不在 Plan 的热点调用中新增系统调用。

## 问题与修复

Linux 4.12 起支持 `arch_prctl(ARCH_SET_CPUID, 0)` 禁用调用线程的 CPUID。此时执行 CPUID 会触发 SIGSEGV；CPU 型号支持该指令并不证明当前线程允许它。语义与 `ARCH_GET_CPUID` 的 1/0 返回值见 [Linux 手册](https://man7.org/linux/man-pages/man2/arch_prctl.2.html)。

原探测在读取在线 CPU 集合后直接执行 CPUID；独立回归先真实禁用当前线程 CPUID，在修复前可复现 general protection exception，而不是合成 Host 的选择失败。

现在仅当原始 `ARCH_GET_CPUID` 系统调用明确返回 1 时，才进入 CPUID 读取。检查位于在线集合 I/O **之后**，不将可能迁移前的线程状态用于迁移后的指令。未知、禁用或查询错误均记录 `.cpuid / .capability_unknown`，保留编译基线，scope 仍为 unknown。公开的 `readXcr0IfEnabled` 同样先检查许可；后续 XSAVE、OSXSAVE、AVX 三位证明及 noinline XGETBV 隔离保持不变。

老内核不支持查询或沙箱拒绝 syscall 时会保守回退，可能减少额外候选；没有通过捕捉异常执行指令试探权限，也没有提升 runtime 默认档位。初始化后主动改变执行许可或执行域仍须重新解析，现有调用方责任不变。

## 回归与独立复核

新增测试真实禁用 CPUID，确认探测不崩溃、XCR0 返回零、known/yes 精确等于编译基线、普通 available 选择回退且 require 返回 `UnavailableProfile`。测试先保存原许可，在断言及回到 runner 前恢复；不支持该操作的机器明确 skip。本机真实执行通过，未 skip。

主集成复核在原版 Zig 0.16.0、Linux x86-64 上运行：

```sh
zig test src/dispatch/tests.zig -O ReleaseSafe --test-filter 'Linux disabled CPUID'
zig build test-dispatch -Doptimize=Debug -j1 --summary all
zig build test-dispatch -Doptimize=ReleaseSafe -j1 --summary all
zig build test-dispatch -Doptimize=ReleaseFast -j1 --summary all
zig build test-kernels test-thread-plan -Doptimize=ReleaseSafe -Dcpu=baseline -j1 --summary all
zig build test-kernels-audit test-thread-plan-audit -Doptimize=ReleaseSafe -Dcpu=baseline -j1 --summary all
```

- 单项真实许可回归 **1/1** 通过；最终 dispatch 三档各 **32/32** 通过。
- 内核两组共 **6/6** 测试通过；thread Plan 实际执行 4,128 输入，错误线程零入口拒绝通过。
- 内核和线程最终 ISA/对象身份审计共 **59/59 构建步骤**通过；不等同于全量发布门禁。原版 XGETBV 守卫审计仍通过。
- Windows x86-64、Linux AArch64 musl 的 dispatch ReleaseSafe **仅交叉编译**通过，没有声称在目标执行。
- `zig fmt --check` 与 `git diff --check` 通过。

首次 ISA 审计被本机缺失的 Python 模块和 PATH 中未暴露的 LLVM 工具阻断。随后复用了已安装缓存中的 iced-x86 1.21.0、capstone 5.0.7，并将 `/usr/lib/llvm-21/bin` 加入 PATH，重跑通过；未更改审计规则或降低检查强度。常规环境应按 `tools/requirements-audit.txt` 安装依赖并使 LLVM 工具在 PATH 可用。

完整三平台发布矩阵、其它沙箱策略和本轮全量门禁未执行，不能将本页作为“整个项目业界最佳”的证明。
