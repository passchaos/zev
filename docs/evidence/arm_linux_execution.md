# AArch64 Linux HWCAP 与实际专用路径

设计 §5 要求 Linux HWCAP/HWCAP2 与 macOS sysctl 分别验证。原有 AArch64 QEMU 核心测试不调用运行时探测，不能据核心测试成功宣称 Linux 专用计划已验证。

新增基线 AArch64 Linux musl 程序创建真实 sealed Host，直接对照原生 startup auxv 的 AES/PMULL、CRC、DotProd、I8MM 位，并要求 process/HWCAP 来源。它通过真实快照解析计划，对 IEEE/Castagnoli 的 4,112 组偏移/长度输入与独立标量哈希比较，覆盖增量更新、128-byte PMULL 最小输入、默认基线计划和实际入口计数。没有使用合成证据绑定机器码。

基线、PMULL、CRC 两个专用对象及最终产物的交叉链接/ISA 审计通过，18/18 步骤成功，见 [arm_linux_execution/isa.json](arm_linux_execution/isa.json) 和 [validation.json](arm_linux_execution/validation.json)。本机是 macOS AArch64，该 Linux 程序未在本机执行。

[31b8c49 CI](https://github.com/passchaos/zev/actions/runs/50934076019) 的独立 `Linux AArch64 HWCAP and specialized execution` 步骤已通过 `qemu-aarch64 -cpu max` 实际执行，见 [ci.json](arm_linux_execution/ci.json)。公开注释记录 HWCAP `0x1effffffb`、HWCAP2 `0xbff47fc77fff` 和 process 作用域；IEEE 选中 `arm_pmull`，Castagnoli 选中 `arm_crc32`，两者实际入口计数各增加一次、后端为 `stage2_llvm`，全部 4,112 组输入及增量检查通过。这证明 Linux guest 中的探测、准入和结果，不计为硬件吞吐；该流水线仍有独立 RISC-V 核心测试失败。
