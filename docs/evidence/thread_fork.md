# fork 后的线程执行域

设计 §5/§6 要求真实 Host 与 Plan 只在其保证的执行范围内使用。子进程应重新初始化执行域、probe/resolve；父进程原有 Plan 保持有效。本批检查原版 Zig 0.16，发现 Linux 的 `std.Thread.getCurrentId()` 缓存 TID，fork 子进程继承该 TLS 缓存，因此原先的冷绑定检查可能接受父进程的 ThreadHost。

`thread_identity.currentNativeId()` 在 Linux 冷初始化和 checkCold 中直接读取内核 gettid，其他已支持平台沿用原生线程 ID 接口。子进程对旧 Host 的首次 resolveWith 会报 WrongThread；重新 probe 后取得不同的 native ID 与单调的新 Zev identity，旧 Plan 的 TLS 检查也会拒绝。热方法不读取 gettid、不初始化 identity，也不更新 atomic；process Plan 不增加线程检查。

这个修正不提供 fork 后调用旧热 Plan 的自动监控。调用方必须在子进程重新初始化，不能在继承的 TLS identity 尚未刷新时把热检查当成新执行域的证明。库没有新增 atfork 钩子、全局构造器或系统向量状态修改。

## 实际验证

`tests/support/thread_fork.zig` 是两个消费程序共用的真实进程测试，不构造 synthetic Host。在启动应用 worker 前 fork，子进程建立自己的 I/O：

1. 先检查旧 owner 和 resolveWith 旧 Host，保证拒绝发生在新 probe/capture 之前。
2. 新 probe 的 native/identity 均与旧 owner 不同，新生成 Plan 能正确调用内核，实际入口计数增加一次。
3. 重新初始化后旧 Host 与旧 Plan 继续拒绝；runtime/direct 的旧方法分别由独立子进程调用，panic handler 要求所有实际入口计数为零。
4. 父进程等待精确退出状态，并继续使用原 Host/Plan 得到正确结果。

`tools/check_thread_fork.py` 执行四种模式、核对父子报告及实际 build_id，并保存产物 SHA-256、完整输出和退出状态。thread-plan CI 的 Linux/macOS 两种优化等级执行该入口，Windows 继续验证原有线程/direct 行为，fork 不在 Windows 开放。

完整 RVV guest 同样执行正向 fork 生命周期。报告必须明确显示 `cached_std=stale`、旧 Host/Plan 拒绝、新 Plan 正确执行和父 Plan 有效，并与本次 guest 的 build_id 一致。它覆盖真实 Linux 内核及 VLEN/许可，但不提供硬件吞吐或任意多线程 fork 的系统调用安全保证。

本机行为与最终 ISA 的原始报告位于 [thread_fork/](thread_fork/)。[16e2e36 CI](https://github.com/passchaos/zev/actions/runs/50987509031) 的 Linux native 线程与完整 RVV guest 两种优化等级共四个任务均成功；公开 RVV 报告显示 cached_std=stale 时旧 Host/Plan 拒绝并重新执行成功。检查状态与精确提交的公开步骤/报告见 [validation.json](thread_fork/validation.json) 和 [ci.json](thread_fork/ci.json)。

本次公开注释没有保留全部逐配置行：RVV 每配置输出三份证据，一步共十二份，公开页面保留十份；原生构建步骤只公开成功而未展示逐个 fork 行。完整 JSON 已由 CI 上传，但尚未在本机下载。后续按 RVV build_id 合并为单份多行注释，并让 native CI 直接执行报告器，保留原有四模式验证。新完整公开报告待后续 CI，不能用旧报告补造缺失行。

[1c11ff8 CI](https://github.com/passchaos/zev/actions/runs/50989471464) 的两个 Linux native 与两个 RVV guest 任务均成功。两个 native 任务各保留八行 fork 证据；两个 guest 各保留十二行，包含四个配置的 kernel/child/parent 报告及实际 build_id。完整公开行与精确提交步骤见 [reporting_ci.json](thread_fork/reporting_ci.json)，未以旧报告补造缺失行。

## 门禁与剩余范围

release-gate 已纳入存在于当前目标的 test-thread-plan、Host 类型负例和 test-thread-fork；已支持的 Linux/macOS 最终 ISA 范围另纳入 test-thread-plan-audit。此次只运行受改动影响的行为、交叉链接和最终 ISA/CFG 步骤，不将其计作完整 release-gate 已通过。

迁移 I/O、亲和性/解析后拓扑变化与依赖固定 VL 的保证仍需各自验证。fork 的生命周期检查不替代这些证据。
