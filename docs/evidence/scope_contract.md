# 作用域保证与重新探测

设计 §5/§6 要求进程共享 Plan 只使用调度范围内共同保证的能力。纯选择器此前允许 `host.scope = thread` 授权 `candidate.scope = process`，把线程事实提升成整个进程的保证；这不满足可复制、跨线程共享计划的契约。

选择器现在要求候选与快照的作用域完全一致，并拒绝 unknown 候选。线程候选也可能依赖线程向量状态，进程快照不能建立这样的事实。因此 process/thread 双向不匹配都返回 `scope_mismatch`，普通 available/planned 策略退回基线，强选返回 `UnavailableProfile`。基线仍是独立的部署承诺。

9 种 required/observed 组合逐一验证：只有 process/process 和 thread/thread 通过。线程事实对进程候选的拒绝还覆盖 0、127 和 usize 最大长度，available/planned 和 require 三种策略；纯选择器只产生 ID，不生成或调用机器码指针。

真实 `probe(io)` 可重新创建冷启动快照。测试分别验证两个新快照保持编译基线的 yes/known 特性，且修改其作用域会使 `inspect` 返回 `InvalidHost`。已有快照复制和 seal 篡改拒绝测试继续通过。原版 Zig 0.16、本机 ReleaseSafe 的 11/11 dispatch 测试通过。

默认公开计划使用进程候选。Linux x86 通过独立 CPUID 与所有 CPUinfo 记录交集建立进程范围，macOS AArch64 使用 sysctl，Linux AArch64 使用 HWCAP；失败保守回退。新增 `.scope = .thread` 以真实线程身份与独立 sealed Host 绑定，跨线程调用在进入内核前被拒绝，见 [thread_plan.md](thread_plan.md)。库没有改变亲和性或向量状态。调用方改变亲和性、向量许可或 VL 后必须重新调用 `probe`/`resolve`，旧快照不自动刷新。

早期本批修正只验证匹配和重新探测。现已有线程身份与绑定，但固定 VL、RVV 线程状态集成和自动 CPU 热插拔处理仍未完成。

后续加强 x86 冷启动快照完整性：每个 CPU 必须有唯一完整的特性记录，并与前后稳定的在线集合逐一匹配。遗漏或变化时不给 process 授权，18/18 dispatch、x86 ReleaseSafe 最终 ISA 审计及 ab31760 原生四档/qemu64 实际执行通过，见 [cpu_snapshot.md](cpu_snapshot.md)。它仍不提供计划创建后的自动拓扑刷新。
