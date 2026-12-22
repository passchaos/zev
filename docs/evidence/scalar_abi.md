# 完整标准标量 ABI 矩阵

设计 §4.2 的跨对象白名单包含八种 8/16/32/64 位有符号/无符号整数、`usize/isize`、`f32/f64`，以及这些类型的连续只读和可写切片。`bool` 继续按已有负例拒绝。此前正例主要覆盖字节、u16、usize/isize 与词向量切片，未逐一核对全部允许类型的参数和返回值。

新增 [kernels.zig](../../tests/abi/kernels.zig) 中的 12 个具体普通 Zig 入口。每个入口同时接收标量、`[]const T` 和 `[]T`，原样返回标量并精确复制有效切片范围。辅助函数在编译期实例化，只有具有完整具体签名的函数进入清单；这也验证未注册泛型助手不受跨对象 ABI 限制。

[consumer.zig](../../tests/abi/consumer.zig) 对每种类型执行 1,260 组计划调用，覆盖普通基线策略、真实可用候选、三个元素偏移、全部 0..9 尾长、三种输出容量、整数边界、NaN payload、signaling NaN 和符号零。浮点结果和输出按位比较；完整输出数组检查前后哨兵。每次计划调用同时检查实际入口计数只增加一次，另验证公开 direct 路径。

额外三个入口超过整数或浮点参数寄存器容量，以冻结的 32/64 位参考检查栈上传参、混合整数/浮点寄存器及 f64 返回。交错参数入口将三组不同元素切片夹在标量之间，对 25 种长度/容量组合验证元素数、顺序、浮点返回及写入范围；void 入口检查空切片和实际入口计数。

本机 AArch64 Debug 和 ReleaseSafe 均为 19/19 步骤、6/6 测试通过。native 消费程序使用 direct；标准基线消费程序实际命中独立 `arm_i8mm` 对象，同时保留 planned 基线路径。全部命令、原始输出、源码摘要和各目标状态保存在 [validation.json](scalar_abi/validation.json)。跨目标编译、Wasm 的实际执行和后续 Linux AArch64 QEMU 运行分别记录，不计为硬件吞吐。

x86_64 Linux musl 与 AArch64 Linux musl 的完整矩阵分别为 20/20 编译/链接步骤通过；本机没有执行这些 Linux 程序。32 位 Wasm 的两个独立消费模块为 16/16 构建步骤通过，在禁用 SIMD 和 relaxed SIMD 的 Wasmtime 52 中各实际执行 3/3 测试通过，包含 `usize/isize` 的目标侧位数、冻结的 32 位混合参数参考以及浮点位模式。Wasm 模块和每份源码的摘要已核对；这不构成 x86 或 Linux AArch64 实际 ABI 执行证据。

`test-scalar-abi` 纳入三平台 CI 与当前 `release-gate`。`test-scalar-abi-compile` 只编译与链接；`scalar-abi-artifacts` 提供可独立执行的两个测试产物。Linux AArch64 CI 使用 `qemu-aarch64 -cpu max` 执行基线消费产物，确认 Linux HWCAP 计划的具体 ABI。

[d701b61 CI](https://github.com/passchaos/zev/actions/runs/50937799927) 的 `Complete scalar ABI matrix` 步骤已在 Linux、macOS 和 Windows 三个 native 平台全部通过；Linux 完整任务及独立 AArch64 QEMU ABI 步骤也已通过，见 [ci.json](scalar_abi/ci.json)。公开注释实际记录 x86_v3 与 arm_i8mm 命中，但逐类型报告只保留部分条目；macOS/Windows 完整任务在当前快照中仍未完成。

报告器现将每个产物的全部类型选档、后端和案例数合成一条注释，避免逐类型输出占满注释额度。3 项报告测试及本机真实 ABI 执行验证通过；两条聚合注释各保留 12 种类型、15,120 组计划案例、f32/f64 选档和实际构建身份，见 [reporting_validation.json](scalar_abi/reporting_validation.json)。ab31760 的 Linux/Windows 完整任务和聚合注释已通过，Linux 原生 x86_v3、QEMU AArch64 arm_i8mm 与 Windows direct 均保留全部类型选档，见 [reporting_ci.json](scalar_abi/reporting_ci.json)。
