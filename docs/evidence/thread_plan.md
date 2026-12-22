# 真实线程绑定 Plan

设计 §5/§6 要求线程事实不能成为进程共享保证。新增 `addKernels` 的 `.scope = .thread`，生成的 `Host` 是独立 sealed ThreadHost，`probe` 与 `resolveWith` 均绑定当前线程；默认 `.scope = .process` 保持现有进程共享模型。两种 Host 无法在编译期互换。

线程身份在冷初始化分配单调、不复用的 ID。TLS 保存当前 ID 和 native thread id；重新探测和绑定时还核对真实 native id。ThreadHost 的 seal 包含能力、作用域与两项身份字段。32 个依次退出的线程证明后续线程无法使用旧身份，包括 OS thread id/TLS 分配可能被复用的情形。多个同配置内核组共享探测模块和身份域。

线程 Plan 的每个方法及 explain 在进入内核前检查 TLS 身份。错误线程触发明确 panic；`checkThread()` 可先返回 `error.WrongThread`，`resolveWith` 拒绝来自其他线程的 Host。runtime/direct 两种线程 Plan 都检查，普通 process Plan 不增加该检查。有效热调用通过一个独立函数读取 TLS，不调用 native-id syscall，不初始化身份，不进行身份分配或 atomic 更新。独立函数避免 Linux AArch64 在迁移调用栈中复用挂起前的 TLS 基址，见 [thread_migration.md](thread_migration.md#linux-aarch64-tls-回归)。

线程 scope 可用于受支持的 64-bit Linux/macOS/Windows 目标；runtime 仍受既有探测平台和 baseline 条件约束。direct 线程 Plan 在 resolve 时只捕获身份，不探测 CPU；进程 direct Plan 保持零状态。底层 `direct` 命名空间仍是直接编译入口，使用者负责其部署前提。

```zig
// 消费方 addKernels 的 options 中：
.scope = .thread,

// 工作线程初始化：
const host = kernels.probe(init.io);
const plan = try kernels.resolveWith(host, .{ .pick = .available });
try plan.checkThread();
const count = plan.countStarts(bytes);
```

真实 process 探测建立的共同 ISA 可在同一个实际线程中形成线程快照，不从合成 Evidence 构造可执行计划。若 I/O 操作期间执行线程改变，快照变成 unknown，记录 thread_scope/scope_changed，并将基线绑定到完成线程。该迁移拒绝路径仍需专门的迁移 I/O 实验；常规 Threaded I/O 已验证。

调用方改变亲和性、向量许可或依赖的 VL 后仍须重新 probe/resolve；库不改变系统向量状态。fork 创建新的执行域，使用者须在子进程重新初始化，不能依赖旧绑定自动刷新；冷绑定检查 native id，重新 capture 会生成新 ID。热身份比较不轮询 kernel id、VL 或拓扑。因此本批不提供自动热插拔/亲和性监控，也不提供固定 VL 不变的独立保证。

后续发现原版 Zig 0.16 在 Linux 缓存 TID，fork 子进程继承缓存，使原冷检查可能误收父 Host。现改为 Linux 冷路径直接读取 gettid，并增加四种真实 runtime/direct fork 生命周期及完整 RVV guest 检查；热路径保持 TLS 检查，见 [thread_fork.md](thread_fork.md)。新执行证据单独归档，旧线程报告不替代 fork 验证。

本机原版 Zig 0.16.0 下，30/30 dispatch 测试通过。ReleaseSafe 的线程行为/ISA 为 36/36 步，两个 Host 类型负例为 26/26 步；ReleaseFast 为 44/44 步、30/30 dispatch。每种优化等级各核对 4,128 组输入，覆盖安全与性能分界；另一个线程可重新 probe 并调用自身 Plan，也可共享 process Plan。

两个独立错误调用进程分别调用 runtime/direct 线程 Plan。自定义 panic 验证所有实际入口计数为零并退出 77；若缺少守卫或内核被调用则退出 78。因此测试实际调用，不只测试 `checkThread`。三组对象及最终程序 ISA 审计通过；process Plan 的 direct/pointer/length 最终 CFG、入口来源和 ISA 检查为 35/35 步通过，未插入线程检查。

原始检查与两个优化等级的 ISA 摘要见 [thread_plan/](thread_plan/)。Linux x86 的交叉链接、Host 负例与最终 ISA 共 39/39 步通过；Windows 的 direct 线程 Plan 交叉链接与 Host 负例为 30/30 步通过。COFF 不支持把多个导入对象合并为单一对象，负例因此用可执行文件构建验证确切的类型错误。新 CI 在三个 native 平台、两个优化等级运行真实线程拒绝和 Host 类型负例；支持的 ELF/Mach-O 平台另做最终 ISA 审计。当前新增三平台目标执行待 CI，Windows PE 最终 ISA 审计仍未开放。

[20b0d98 CI](https://github.com/passchaos/zev/actions/runs/50972658966) 已公开五套实际行为报告：Linux/Windows 两个优化等级、macOS ReleaseSafe，各 4,128 输入及 runtime/direct 零入口拒绝通过。macOS ReleaseFast 因未取得托管 Runner 取消且未执行，整个六任务矩阵不计为全部成功；原始报告见 [ci_partial.json](thread_plan/ci_partial.json)。同一运行的 SVE/RVV 基础任务已完成，完整 native 矩阵仍在执行。

本批建立身份和绑定边界，不把固定 VL、自动亲和性或性能收益计为完成。后续 RVV 已接入真实 ThreadHost 和 thread-only riscv_v Profile，生成 Plan 与最终 ISA 的本地检查通过；0648229 的完整 guest 生成 Plan 多 VLEN/无 V 和许可转换共 131,328 输入通过，见 [rvv_runtime.md](rvv_runtime.md)。这不代替全部 native 线程任务的验收。
