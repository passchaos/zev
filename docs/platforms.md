# 平台状态与证据范围

以下状态分别记录构建、实际执行、指令隔离与性能，不将它们合成一个“平台已通过”。完整目标继续由 [implementation.md](implementation.md) 追踪。

| 目标与范围 | 构建与实际执行 | 指令与准入验证 | 性能状态 |
|---|---|---|---|
| x86-64 Linux，ReleaseSafe 通用发行 | baseline、v2/v3/v4/VPOPCNTDQ、独立 PCLMUL/SSE4.2、LLVM/自托管对象均已构建；原生与 qemu64 有实际命中/回退证据 | 对象与最终程序、裁剪、ELF LTO 和 XGETBV 守卫已审计；完整在线 CPU 快照在 ab31760 原生和 qemu64 执行通过 | 有 count/CRC/lexical/Huffman 对照；冻结 count 复验保留基线，其他部署分布仍待复验 |
| x86-64 Linux 严格 baseline，Debug | musl C 启动的 direct 程序在无 BMI 客体完成切片差分、单 lane 和 panic 检查 | 基线对象及最终 ELF 审计通过，默认 Zig 启动配置另行记录。[证据](evidence/linux_debug_direct.md) | 未测硬件吞吐 |
| AArch64 macOS，本机 | 核心、direct/runtime、全部标准标量 ABI、真实工作负载与归档消费实际执行通过 | sysctl、PMULL/CRC/DotProd/TBL、对象和最终程序已验证；Mach-O 消费方 LTO 被原版 Zig 拒绝 | 已有冻结文档行计数与 Vort gzip/VHDX 调用序列复验。部署策略按入口保留已验证的基线。见 [Vort CRC](evidence/vort_crc_calibration.md) |
| AArch64 Linux，QEMU | Debug 核心、HWCAP/auxv、PMULL/CRC 的 4,112 组输入和完整标量 ABI 已实际执行 | 基线与专用对象、最终产物已审计；HWCAP 来源及实际入口计数已核对 | 未测硬件吞吐；QEMU 只提供行为证据 |
| RISC-V 64 Linux，QEMU | Debug 核心与窄整数回归已执行；thread-only 生成 Plan 的两优化等级编译及 0648229 full guest 多 VLEN/无 V、131,328 输入和真实许可转换通过 | RVV 独立对象、最终生成 Plan guest ISA 与实际低报拒绝通过；真实 ThreadHost 分开核对硬件/当前许可并密封 control，未知许可不授权；新生成 Plan 的八份报告另行归档，未复用旧 raw ABI 证据 | 未测硬件吞吐 |
| Wasm32 WASI，scalar / simd128 | 两个模块独立交付，三个优化等级有执行证据；32 位标准标量 ABI 实际通过 | scalar 在禁用 SIMD 的引擎中执行；SIMD 模块在禁用 SIMD 时于实例化前被拒绝 | 未作为其他 CPU 的吞吐证据 |
| Windows native CI | 核心、intrinsics、标准标量 ABI、独立消费包、静态库和真实 Huffman 已执行 | 当前 auto 使用 direct；runtime 探测与 PE 最终 ISA 审计尚未开放 | 未完成 Windows 部署性能准入 |
| x86-64 FreeBSD direct，Debug／ReleaseSafe | C 启动的两份基线程序在无 BMI 的 FreeBSD 14.4 QEMU 客体实际执行，通过差分、单 lane 与 panic 检查 | 两份 C 启动产物严格 ISA 审计通过，auto 生成为 direct。默认 Zig 启动的 ReleaseSafe 对照仍因标准库 TZCNT 被拒绝。[证据](evidence/freebsd_direct.md) | 未测硬件吞吐 |
| Linux AArch64 SVE 可伸缩切片内核 | ReleaseSafe/ReleaseFast 交叉编译及 QEMU 的 128/256/512-bit、原 Plan 改变线程 VL 与无 SVE 回退全部通过，共 131,328 组输入 | HWCAP_SVE、OS 状态与密封 VL 诊断已实现；对象/最终基线隔离、真实对象低报及错误目标/后端拒绝通过 | 未测硬件吞吐；默认计划保留基线 |
| SVE2 可伸缩专用后端 | 尚未实现；现有 `Block` 保持编译期固定 lane | 专用对象与部署验证仍待实现 | 未验证 |

baseline 是部署承诺。需要通用发行时，消费程序自身也按相应目标的 baseline 构建；`-Dcpu=native` 面向已知部署 CPU。`Manifest` 与 `Plan.explain` 给出实际模式、选档、后端和拒绝原因。

已有额外档位包含可校准的实现；默认裸签名保留基线，明确的 `cases` 决定编入与性能分界。删除某个 case 或使用 `deny` 即可撤销该优化，算法的 `requires_len` 保持原有安全约束。归档消费测试在同一份业务源码上验证 native、baseline 与清空候选三种配置，见 [archive_package.md](evidence/archive_package.md)。

主要证据：[profile_execution.md](evidence/profile_execution.md)、[cpu_snapshot.md](evidence/cpu_snapshot.md)、[object_backends.md](evidence/object_backends.md)、[arm_linux_execution.md](evidence/arm_linux_execution.md)、[riscv_shift.md](evidence/riscv_shift.md)、[wasm_modules.md](evidence/wasm_modules.md)、[scalar_abi.md](evidence/scalar_abi.md)。性能准入详见各工作负载证据与设计 §7.2。
