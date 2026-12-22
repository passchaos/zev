# 探测失败来源与密封诊断

设计 §5/§6 要求探测失败保守回退并能解释原因。此前 x86 的文件读取、损坏快照和在线集合变化都直接返回，只留下 unknown 作用域；解释报告无法区分这些原因。AArch64 Linux 还会在 auxv 被截断或缺少 AT_NULL 时发布已读取的部分事实。

真实 Evidence 新增可选 `failure = { stage, reason }`，并纳入 Host seal。阶段区分 CPUID、在线集合前后读取、CPUinfo、auxv、sysctl 和未开放平台；原因区分打开/读取失败、数据损坏/不完整、作用域变化与未知能力。生成 Plan 的 explain 和 writer 输出 `probe_failure`，direct 仍返回 null 并保持无探测。诊断只保存到冷数据，不进入函数调用路径。

未知作用域带实际探测失败时，额外候选报告 probe_unknown；明确的禁用与架构/作用域不匹配仍保留各自原因。普通策略回退，指定不可用档位显式失败。篡改真实 Host 的 failure 会被 seal 拒绝；没有给合成证据创建可执行计划的接口。

auxv 解析拆到 [arm_auxv.zig](../../src/dispatch/arm_auxv.zig)，先验证记录边界、重复能力 tag 与真实终止，再发布事实。损坏或未终止数据不给新的能力；缺少一项能力 tag 时保留另一项独立确认的事实，并报告 incomplete_data。重新解析会替换旧观察值，实际编译基线由 probe 单独恢复为部署承诺。

本机 23/23 dispatch 测试、真实内核/静态库及热路径为 91/91 步骤通过；20/20 Linux AArch64 及 41/41 Linux x86 交叉编译/最终 ISA 审计通过。Linux AArch64 执行程序还要求完整 HWCAP 探测不带失败记录，见 [validation.json](probe_failure/validation.json)。3b5a250 的 Linux、Windows 完整任务和 dispatch、静态实例以及 Linux AArch64 HWCAP/热路径实际步骤已通过，公开报告包含 PMULL/CRC 的 4,112 组输入与 558 次热路径调用；macOS 因托管 Runner 未取得而取消，全流程仍未完全通过，见 [ci.json](probe_failure/ci.json)。
