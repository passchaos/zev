# 独立 x86 档位执行与严格 Debug 剩余项

本批继续落实设计 §5/§7：baseline、x86_v2、x86_v3、x86_v4、x86_v4_vpopcntdq 分别构建，不将 v4 当成 VPOPCNTDQ 的证明。新增基线 Linux musl 程序为每个真实可用档位强制解析文本计数和 u64 位计数，并与基线及独立标量参考比较 8 个起始偏移 × 514 个长度，共 4,112 组输入。它检查实际入口计数、真实后端、默认 planned 保留 base 和强选失败；qemu64 模式要求全部额外档位不可用。

首次构建发现已有 v2/v4 尚未完整分类：LLVM `evex512`、`fast_gather`、`fast_vector_fsqrt`、`slow_unaligned_mem_32` 触发未知特性拒绝。EVEX-512 是 ZMM/64-bit mask 编码模式，现在按真实 CPUID AVX-512F 位和各 CPU 的 `avx512f` 事实准入，仍保留完整 AVX-512 子集及 XCR0 要求。其余三项经 Zig 的原始描述核对为成本/调优信息，排除执行需求，不删除真实指令位。

13 项分派测试通过，新增检查分别拒绝缺 AVX-512F、缺 OS ZMM 状态和缺 VPOPCNTDQ 的情况。五个对象和最终产物的 ISA 审计通过，27/27 构建步骤成功；真实 VPOPCNT 编码存在。见 [profile_execution/isa.json](profile_execution/isa.json) 与 [validation.json](profile_execution/validation.json)。本机是 AArch64，Linux x86 程序未在本机运行；原生与 qemu64 的实际执行由新 CI 单独提供，不能把这些交叉编译证据当作硬件收益。

c6da1ea 的 Linux CI 现已确认四个额外档位各自原生执行通过 4,112 组输入和实际入口计数；同一程序在 qemu64 下四个强选均不可用，计划保留基线。原始注释见 [profile_execution/ci.json](profile_execution/ci.json)。这是逐档行为与真实准入证据，不是吞吐或默认性能策略准入。

同时复核严格 x86 Debug 基线：函数分段加链接 GC 去除了此前未使用的 `compiler_rt` 违规，最终仍有 `std.mem.Alignment.fromByteUnits` 的 TZCNT 超出严格 baseline 声明。原版编译器和 BMI 检查没有修改，该产物继续拒绝；此结果是缩小了剩余问题范围，不是 Debug 基线准入成功。试验选项为 `-Dtest-function-sections=true`。

新 CI 的 QEMU 报告已定位到 RISC-V `TestExpectedEqual`，AArch64 同一步骤执行通过；失败发生在浮点归约测试附近，原公开注释缺少数值和完整阶段。现有浮点测试新增模式/长度/期望与实际位模式诊断，公开报告器保留 expected/found 行，数值规则和断言不变。本机对应的 AArch64/RISC-V Debug 编译 4/4 步骤通过，浮点归约的针对性本机检查通过。确切 RISC-V 位差仍等待新 CI。

后续完整注释纠正了“浮点附近”的推断：失败是整数平均值，期望 128、实际 0。单 lane 无符号子字宽移位的 Debug 代码生成已复现并修正，新的目标执行等待 CI，见 [riscv_shift.md](riscv_shift.md)。

同一 CI 的 Windows 单元测试为测试进程一分多钟未响应，尚无对应断言；新增明确测试产物名称，并将单元构建串行，避免各验证任务竞争和泛化的 `test.exe` 隐藏失败对象。原始 QEMU、超时和 Debug GC 记录见 [ci_qemu_remaining.json](ci_qemu_remaining.json)。

本批不提升任何默认优化，不将未执行的档位计为通过，完整设计目标继续保留剩余平台、线程状态和性能准入要求。
