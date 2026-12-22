# x86 进程 CPU 快照完整性

设计 §5 要求共享 Plan 只使用调度范围内共同保证的能力。旧解析器只统计 `flags` 行：一个完整 CPU 后跟一个缺少特性记录的 CPU，仍返回成功；这些已知记录的交集可能被当成完整进程保证。独立回归先复现期望 `InvalidCpuInfo`、实际返回 1，见 [before.txt](cpu_snapshot/before.txt)。

纯解析现在拆到 [cpuinfo.zig](../../src/dispatch/cpuinfo.zig)。每个 processor ID 必须唯一并递增，且恰有一条 flags；缺失、重复、孤立或损坏的记录均失败。ID 必须与 Linux 在线 CPU 列表逐一对应，支持稀疏单值和范围，不用固定 CPU 数组或分配内存。最后一个没有换行的记录仍参与检查。

真实 [x86_probe.zig](../../src/dispatch/x86_probe.zig) 在 CPUinfo 读取前后分别读取 `/sys/devices/system/cpu/online`。只有完整覆盖且前后列表一致，才提交特性交集并建立 process 作用域。在线文件缺失、读取截断、格式错误、CPU 记录遗漏或集合变化都保守回退；库不改变亲和性、线程状态或任何其他进程。

本机 Debug/ReleaseSafe 的 18/18 dispatch 测试均通过，包含混合能力 CPU、稀疏在线范围、遗漏/额外 CPU、重复/重叠范围、缺失/重复 flags 和原有选择器性质。x86 ReleaseSafe 的四个独立档位、基线探测器和最终程序 ISA 审计为 24/24 步骤通过；实际产物摘要已与报告核对，XGETBV 保留一个经过守卫的调用边，真实低报负例仍被拒绝。命令、源码摘要和报告见 [validation.json](cpu_snapshot/validation.json) 与 [isa.json](cpu_snapshot/isa.json)。

本机为 macOS AArch64，改后的 Linux x86 探测器未在本机执行。[ab31760 CI](https://github.com/passchaos/zev/actions/runs/50939934945) 的 Linux 完整任务已通过；四个额外档位各实际执行 4,112 组输入并检查计数，qemu64 全部拒绝强选，基线受限程序也通过，见 [ci.json](cpu_snapshot/ci.json)。原生额外档位能够被真实 Host 准入，要求新的完整在线快照成功建立 process 保证。

后续将单 CPU 的 CPUID 和向量状态保存在临时快照中。在线集合与 CPU 记录全部验证成功才发布交集。读取失败或集合变化时，快照只携带基线和失败原因。Linux 真实绑核、重新解析及注入在线集合变化的检查见 [thread_affinity.md](thread_affinity.md)。计划创建后的 CPU 热插拔、亲和性或许可变化仍要求调用方重新 probe/resolve。
