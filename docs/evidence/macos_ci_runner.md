# 同一 macOS Runner 上的三份发布收据

`015433e` 的 ReleaseFast、ReleaseSafe 线程任务都因 GitHub 托管 runner 未领取而取消，`bd473b5` 的 ReleaseSafe 线程任务再次被取消。GitHub 同时提示 macOS ARM64 runner 容量紧张。两档线程验证现在由原生 macOS 任务顺序执行。Linux 和 Windows 沿用原生线程任务矩阵，并与 macOS 共用线程验证步骤。[首次取消记录](https://github.com/passchaos/zev/actions/runs/51036447315) · [重复取消记录](https://github.com/passchaos/zev/actions/runs/51038905138/job/157581738005)

发布门禁仍逐项要求 19 份配置证据。两档线程产物安装到 `zig-out/thread-ci/<optimize>/zig-out`，收据保留相同的逻辑文件名和不同的 SHA-256。共享构建缓存中的 ISA 报告按产物摘要查找，再核对优化等级。原生任务以及两档线程验证分别上传收据。

本机 Apple Silicon 使用原版 Zig 0.16.0，运行从共用行动中读取的 ownership、fork、migration 和 thread_isa 步骤。两档均真实执行通过，包含三种线程归属情况、四种 fork 情况及正常和错误线程恢复。macOS 的迁移证据限于 `driver`。两个优化档的收据分别用实际产物和报告采集并复验。交叉指定对方的安装目录时，门禁拒绝其 ISA 优化等级。工作流通过 actionlint 1.7.7 校验。[本机摘要](macos_ci_runner/validation.json) · [本机报告](macos_ci_runner/local_reports.json.gz)
