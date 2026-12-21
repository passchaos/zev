# 当前库门禁与历史原型

原 `release-gate` 的性能依赖实际运行 `bench/prototype.zig`，可能让历史原型成绩被误认为新库证据。现在历史命令明确命名为 `prototype-bench`、`prototype-bench-matrix`、`prototype-bench-gate` 和 `prototype-release-gate`，原型代码与历史证据保留。

当前 `bench-gate` 从原始归档重新验证冻结 count 策略决定；当前 `release-gate` 纳入新库核心、内核生成、ABI 负例、纯选择器、外部包、静态库、真实负载、Wasm 双模块实际运行、支持平台的最终 ISA 审计和标签一致性。它不再依赖历史原型基准。`publish-gate` 继续额外要求可验证的签名标签。

当前策略归档的结论是保留基线，门禁不把拒绝的候选提升为默认，也不把 count 场景证据当成其他内核或整个设计的完成证据。`docs/implementation.md` 的剩余要求仍然成立。

CI 的实际失败现已能够通过公开注释定位：046dd33 的 Linux 失败是缺少 llvm-objdump；Windows 静态库已经通过，后续失败为标签 smoke 检查。工作流补齐 Linux 的 LLVM/Clang，并为标签检查添加错误报告。标签失败的具体原因仍需下一次公开注释，不能据此声称已修复。
