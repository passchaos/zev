# Linux x86 执行范围与亲和性变化

Linux x86 的 process Host 覆盖全部在线 CPU，即使当前线程只允许运行在其中一个 CPU 上。先读取在线集合，再观察 CPUID 和 XCR0、与 `/proc/cpuinfo` 的逐 CPU flags 取交集，最后再次读取在线集合。临时结果仅在所有在线 CPU 都有完整记录、两次集合一致时发布。失败时保留编译基线能力、`.unknown` 范围与具体失败阶段。迁移到不同线程的 ThreadHost 同样丢弃临时能力，基线绑定到恢复线程。

`thread-affinity-report` 使用真实 Linux `sched_getaffinity`、`sched_setaffinity`、`getcpu` 和 `gettid` 核实同一线程从其允许集合中选择的两个 CPU，顺序绑定并恢复原掩码。线程 Plan 在每次变动后重新 probe/resolve。测试用已覆盖整个在线集合的同一 process Plan 在两个 CPU 和恢复的允许集合里执行，并验证每次选中的入口计数及标量结果。该样例要求至少两个可用 CPU。

同一程序用真实 `/proc/cpuinfo` 以及首次 sysfs 在线集合，仅替换第二次打开的在线文件内容，确定性构造读取期间在线范围变化。失败快照只能绑定基线路径，强制 `x86_v2` 返回 `UnavailableProfile`。检查同时要求 `online_after/scope_changed`、无额外 ISA 或向量状态事实，并观测一次基线调用和零次额外入口调用。

本页的绑核使用实际系统调用，在线集合变化由文件内容注入。独立 Linux guest 使用内核 CPU 上下线接口验证实际集合改变，见 [x86_hotplug_guest.md](x86_hotplug_guest.md)。应用在执行域变化后重新探测并替换现有快照和 Plan，调用路径只使用解析时已验证的状态。

Linux x86 CI 的 ReleaseSafe 和 ReleaseFast 都会生成运行报告。线程迁移的同版本矩阵增加 Linux AArch64 两个优化等级，运行同一个真实 probe I/O 迁移用例。构建产物的报告包括生成组的 build ID 和最终验证程序的 SHA-256。

`abaf781` 的两个 Linux x86 原生任务已通过真实亲和性切换、在线读取变化注入、迁移和最终 ISA 检查。公开步骤见 [ci.json](thread_affinity/ci.json)。同一次 CI 的 AArch64 任务发现并复现了跨挂起的 TLS 基址缓存，见 [thread_migration.md](thread_migration.md#linux-aarch64-tls-回归)。

TLS 修复后，`cd29896` 的两个 Linux x86 任务均公开了 CPU 0→1、原掩码恢复、实际 `x86_v2`、六次有效入口调用和注入后一次基线调用。记录含 process 与 thread 各自的构建 ID。[修复后的执行报告](thread_migration/arm_tls_ci.json)

原版 Zig 0.16.0 的本机 ReleaseSafe dispatch、线程归属、fork 和迁移验证共 50/50 步骤、31/31 测试通过。本机 macOS 的迁移仅验证 switch driver。Linux x86 和 AArch64 的 ReleaseSafe、ReleaseFast 线程 Plan 与迁移程序交叉链接及最终 ISA 审计分别为 51/51 步骤。命令和结果见 [validation.json](thread_affinity/validation.json)。

```sh
zig build thread-affinity-report -Doptimize=ReleaseSafe -j1
zig build thread-affinity-report -Doptimize=ReleaseFast -j1
```
