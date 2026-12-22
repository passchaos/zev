# 当前库门禁与历史原型

原 `release-gate` 的性能依赖实际运行 `bench/prototype.zig`，可能让历史原型成绩被误认为新库证据。现在历史命令明确命名为 `prototype-bench`、`prototype-bench-matrix`、`prototype-bench-gate` 和 `prototype-release-gate`，原型代码与历史证据保留。

当前 `bench-gate` 从原始归档重新验证冻结 count、两种 Vort CRC 和 Hetu lexical 策略。`release-gate` 纳入新库核心、内核生成、ABI 负例、纯选择器、外部包、静态库、真实负载、Wasm 双模块实际运行、支持平台的最终 ISA 审计和标签一致性。`publish-gate` 额外要求可验证的签名标签。[Vort CRC](vort_crc_calibration.md) · [Hetu lexical](hetu_lexical_calibration.md)

当前策略归档的结论是保留基线，门禁不把拒绝的候选提升为默认，也不把 count 场景证据当成其他内核或整个设计的完成证据。`docs/implementation.md` 的剩余要求仍然成立。

后续 release-gate 已纳入当前目标存在的 test-thread-plan、Host 类型负例和 test-thread-fork；已支持的 Linux/macOS 最终 ISA 范围另纳入 test-thread-plan-audit。本批针对性生命周期/链接/ISA 检查不等于重新执行整个 release-gate；SVE/RVV 外部 guest 结果和剩余发布证据仍需聚合，见 [thread_fork.md](thread_fork.md)。

CI 的 `release-evidence` 现要求原生、线程、SVE、RVV 和 x86 完整 guest 的 19 个同提交配置。每个配置核对真实产物与报告摘要，最终汇总校验同一工作流的完整覆盖。发布/标签任务依赖矩阵验证，其运行状态按提交单独记录。配置范围和各平台验证边界见 [release_evidence.md](release_evidence.md)。

CI 的实际失败现已能够通过公开注释定位：046dd33 的 Linux 失败是缺少 llvm-objdump；36f57d7 已推进到裁剪文件审计，但 ELF 文件类型被节类型覆盖造成误判。Windows 静态库已经通过，标签 smoke 的未引用参数被 shell 拆成 `-Drelease-tag=v0 .1.0`。50888b2 修正这两项原因，具体证据与本机工具限制见 [ci_platform_fixes.md](ci_platform_fixes.md)。修正后的远端结果仍待确认。

词向量的首批合成形状对照由 `tools/check_lexical_evidence.py` 复算。后续冻结 Hetu 复验使用真实 BF16 权重、完整 Plan 和互斥的训练/留出请求，已验证并保留默认基线。[Hetu 复验](hetu_lexical_calibration.md)

CRC 首批合成对照由 `tools/check_crc_evidence.py` 复算。早期在 AArch64 上已记录单版本 table 路径的差距，后续 PMULL/CRC 对象和冻结的 Vort 留出复验见各自证据。这里的旧样本不参与新策略选择。

9f0fb77 的 Windows/macOS 全任务已通过；Linux 完成前序内核、裁剪/LTO、交叉和 Wasm 检查后，在 QEMU 安装返回 100。工作流改用 qemu-user 并公开安装错误，后续结果仍待确认，见 [ci_9f0fb77_status.json](ci_9f0fb77_status.json)。

后续 c38c6b1/c81b0c8 的三平台 CI 已成功，QEMU 安装及执行不再阻塞，见 [ci_qemu_success.json](ci_qemu_success.json)。本批后续 PMULL 与硬件 CRC 原语单独验证语义、保护页、特性拒绝及 ISA 隔离；最终 42 份真实 Highway 对照表明长输入改善，也保留短输入和 native 对照退化，因此默认性能 case 仍未提升，见 [polynomial_intrinsics.md](polynomial_intrinsics.md)。

Huffman 新增单版本组与独立 x86_v3/arm_i8mm 实验组，真实 FSE 字面量、独立逐位/整帧参考、保护页和最终 ISA 检查通过；单版本 Plan 明确为 0 字节，实际仅编入基线。18 份本机最终原始记录经 check_huffman_evidence.py 复算，额外档位没有全面稳定收益。x86 基线的非零 bit-scan 显式使用 BSF，v3 的 YMM/TZCNT 已匹配通过审计的对象摘要，见 [huffman_single_version.md](huffman_single_version.md)。x86 的新 CI 吞吐实验仍待实际执行。

01c289e 的 Linux Unit tests 后续失败只公开了退出码；该步骤和 native intrinsics 步骤现统一经 report_ci.py 输出可定位的公开错误。未取得精确错误前，不把该失败推测为已经解决。

c4deb31 的公开错误定位为原版 Debug x86 后端拒绝 CRC 字节原语的 q 约束。最终使用 eax/cl 绑定和无后缀 crc32，Debug 交叉编译、LLVM 编译及最终 x86 ISA 审计通过，见 [ci_crc_debug_constraint.json](ci_crc_debug_constraint.json)。修正后的远端执行仍待确认。

设计附录的三个文件现逐字与 design.md 对照，本机 8320 组输入匹配 baseline/native 两个对象，x86 baseline/v3 交叉链接通过。test-proof/test-proof-cross 纳入 release-gate 和 CI，见 [appendix_proof.md](appendix_proof.md)。该私有直接调用程序不代替 CPU 准入或性能验收。
