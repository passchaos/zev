# RVV 真实线程 runtime 与最终 ISA

`riscv_v` 是 Linux RISC-V 64 的独立 `.scope = .thread` Profile，目标为解析后的 baseline+v，专用对象使用原版 LLVM。process scope 不编入该候选，未支持平台维持 direct。没有 prefer_from 时默认计划保留基线，available/require 仍需满足真实硬件与当前线程许可。

真实 ThreadHost 通过 HWPROBE/ELF 独立 ISA 和 PR_RISCV_V_GET_CONTROL 的 current 字段建立权限。RVV permission 与 raw control 纳入 seal，native/TLS 身份沿用线程绑定约束。current unknown/off 不被 next/inherit 授权；重启用后必须重新 probe/resolve，旧 Plan 不自动提升。

Linux HWPROBE 的 IMA_V 定义为 ratified V 1.0，包含 Zve32/64 和最低 VLEN 128 的标准架构约束。本实现显式列出此规范保证的子集，不在运行时调用 Zig CPU 模型的 dependency expansion；标量 F/D/CSR 等基线仍是独立部署承诺。未知/负向 ELF 初始快照不能替代当前硬件或许可。

guest 的 countStarts/vectorBytes 改为 `addKernels` 生成的具名普通方法。真实 Host、owner guard、逐入口 selection、函数槽和实际 observer 都参与调用；不存在手工选择专用机器码入口。子进程 OFF 时 available 返回 base、require 显式失败，ON 后 fresh Plan 调用 riscv_v，而旧 Plan 保留 base。默认 planned 在所有输入仍保留 base。前一版手工普通 ABI 的行为证据另见 rvv_guest.md。

[0648229 CI](https://github.com/passchaos/zev/actions/runs/50984328565) 的 ReleaseSafe/ReleaseFast 两个 full Linux guest 任务均成功。八份实际报告全部包含 `plan=thread` 和实际 build_id，覆盖 VLEN 128/256/512 与无 V、共 131,328 输入，保护页及真实 OFF/ON 后重新解析通过。编译步骤同时执行生成对象与最终 guest ISA 审计；[ci.json](rvv_runtime/ci.json) 保存成功步骤、完整公开报告、initramfs 身份与 CI 归档摘要。归档 ZIP 的字节未在本机重读，不把本机 ISA 报告冒充该 CI 的逐字节报告。整个 native 矩阵尚未完成。

最终审计新增 RISC-V opcode 跳转、conditional branch、AUIPC/JALR 与 compressed jump 归属，按实际字节解析目标而非反汇编标签。专用 ABI entry 的可达闭包与 baseline boundary 分开验证；VL/VTYPE/VLENB 等 CSR 和向量操作不得出现在 baseline。使用原版 LLVM cc1as 按精确目标特性逐条重组验证，并核对实际对象摘要与导出的组身份数据。

本机原版 Zig 0.16.0，两个优化等级各 20/20 guest/最终 ISA/dispatch 步骤、31/31 dispatch 通过。实际 riscv_v 对象在 baseline 权限下被拒绝；五项 RISC-V transfer、六项 RVV opcode/CSR、既有 27 项 ISA/边界检查通过。线程/process 实际行为、process hot-path CFG 和最终 ISA 回归为 68/68 步通过。

当前控制流归属覆盖编译器常见的直接与相邻 PC-relative transfer。未知间接调用仍不作为推测的直接目标；完整合法性继续依赖声明 ABI boundary、所有剩余函数的基线审计和现有符号归属约束。更多异常 PC-relative 控制流与实际 ThreadHost 跨线程目标矩阵还需随配置扩展验证。[裁剪与 LTO 验证](rvv_strip_lto.md)

本机最终产物审计与检查状态见 [rvv_runtime/](rvv_runtime/)。成功 full Linux CI 的报告均带 `plan=thread` 与实际 build_id，未使用前一版 raw entry 报告代替生成 Plan 执行证据。QEMU 只证明行为；没有据本批提升默认性能，也不计为 hardware throughput。
