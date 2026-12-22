# 真实 probe I/O 的线程迁移

设计 §5/§6 要求每线程事实只授权其实际执行范围。新增实验使用原版 Zig 0.16 的 fiber Context/Switch：在探测的真实文件打开回调内挂起，保存原调用栈，再由另一条原生线程恢复同一个 fiber；原 I/O backend、文件路径和数据均保留。使用独立栈，不设置 CPU 事实、Host 字段或内核指针。

两个线程通过 release/acquire 握手交付已保存的上下文。恢复线程的 native ID 与 Zev Key 先独立采集；实验要求完成后的 ThreadHost 绑定该 Key，原线程的 Host/Plan 保持有效。Linux 的回调处于实际 probe 内，返回事实必须为 unknown scope、thread_scope/scope_changed，并清除 SVE/RVV 线程状态。available Plan 只能执行 base，强选被拒绝，实际入口计数增加一次。原线程使用该 Host/Plan 时分别拒绝；另一个独立进程实际调用错误线程的方法，要求零入口 panic。

macOS probe 使用同步 sysctl，没有 I/O 挂起点。本机运行只验收同一 fiber 驱动、真实线程改变、正常 Host/Plan 的绑定和错误线程拒绝，报告明确为 mode=driver；Linux 必须报告 mode=probe，不能用本机 driver 结果替代它。

## 原版 fiber 接口的调用边界

直接内联切换时，本机反汇编发现切换前的调用者值保存在 LR，恢复后继续使用而被 fiber 内的普通调用覆盖；普通单参数 wrapper 则没有把消息放入标准汇编读取的第二参数寄存器。驱动使用独立、导出的双参数 C ABI wrapper，固定 x1/rsi/a1 中的消息，并让编译器在独立帧保存调用者寄存器。仍调用原版标准 fiber 实现，没有修改编译器、复制 CPU 状态或设置 TLS 为原线程值。

RISC-V guest 使用真实 Linux 线程与 TLS，分别在有 V 与无 V 下运行相同实验；PID 1 在完成正例后 fork/exec 同一程序验证零入口拒绝。initramfs 与固定 Linux Image 沿用已有工具。QEMU 不提供硬件吞吐证据。

## 最终 ISA 与证据

实际普通 countSpecial/RVV 对象带有本档的局部 panic/Writer 回调。最终审计初次把这些函数计入 baseline：链接重定位将 ADDI 的 mv 别名和 JALR 的省略零偏移改成普通偏移形式。现按实际编码的寄存器与操作归一化这些别名，保留变更寄存器/操作的负例；不豁免 baseline 指令。对象与最终局部符号和函数长度已核对，两种优化的 RISC-V 最终审计通过。

本机两种优化各 20/20 driver/最终 ISA 步骤通过；x86/Linux、ARM/Linux 各 18/18 交叉编译/最终 ISA，RISC-V guest ReleaseFast 18/18 步通过，ReleaseSafe 的编译/最终审计也通过。六项 RISC-V flow、六项 RVV encoding/CSR、27 项既有 ISA/边界自检通过。原始行为与匹配产物 SHA-256 的 ISA 报告见 [thread_migration/](thread_migration/)。

[e958d80 CI](https://github.com/passchaos/zev/actions/runs/50999518079) 的 Linux native ReleaseSafe/ReleaseFast 两个任务均成功：mode=probe、原线程 Plan 有效、恢复线程仅执行 base、强选拒绝和错误线程零入口通过。RISC-V ReleaseFast 完整 guest 的有 V/无 V 两种配置也实际通过，包含独立 exec 子进程的错误线程调用。macOS ReleaseFast 的 mode=driver 单独记录。精确提交、成功步骤和完整报告见 [ci.json](thread_migration/ci.json)。

本批检查已接入 thread-plan/rvv-guest 任务与适用目标的 release-gate；QEMU 只提供行为证据。历史 e958d80 的公开记录未取得 RISC-V ReleaseSafe 的成功报告。

## Linux AArch64 TLS 回归

`abaf781` 首次在 Linux AArch64 原生 CI 执行此用例，ReleaseSafe 和 ReleaseFast 都报 `WrongDestinationBinding`。最终反汇编显示 LLVM 在第一次 probe I/O 之前读取 `TPIDR_EL0`，从另一个原生线程恢复后仍使用原线程的 TLS 地址检查及写入身份。Linux x86 的两个原生亲和性任务已成功，ARM 的两个 fork 检查也已成功。原生失败和 AArch64 ReleaseFast 修复前后的指令节选见 [arm_tls_regression.json](thread_migration/arm_tls_regression.json)。

冷路径在独立函数捕获当前线程的身份及 native TID。所有热绑定检查经禁止内联的 TLS 读取函数进行，volatile 读取防止同一个调用方在挂起前后复用读取结果。这个读取函数不进行系统调用、原子操作或分配；process Plan 不需要线程检查。测试在同一个 fiber 栈帧中用源 Plan 在挂起前检查成功，在另一原生线程恢复后检查失败，并验证原线程恢复后的 Plan 仍有效。

本机 ReleaseSafe/ReleaseFast 各 50/50 步骤通过，覆盖 driver、fork、错误线程调用和迁移产物 ISA。Linux AArch64 和 x86 每个优化等级的交叉构建和 ISA 审计为 49/49 步，RISC-V guest 各为 18/18 步。[构建与执行记录](thread_migration/arm_tls_validation.json)

`cd29896` 的原生 Linux x86/AArch64 以及 RISC-V 完整 Linux guest，各自的 ReleaseSafe/ReleaseFast 实际 probe I/O 迁移均通过。RISC-V 每种优化等级都覆盖有 V 和无 V，实际错误线程调用的入口计数为零。x86 同轮还验证 CPU 0→1 的真实亲和性变化、恢复原掩码以及注入在线集合变化后的基线回退。公开步骤与执行行见 [arm_tls_ci.json](thread_migration/arm_tls_ci.json)。
