# 完整 Linux guest 的 RVV 正向验证

User-mode QEMU 的 RVV 当前线程控制返回 EINVAL，因此此前的状态检查只证明未知许可不被授予。完整 Linux guest 使用已固定摘要的 Alpine 3.23.3 / Linux 6.18.7-0-lts 预编译内核，配置启用 RVV、默认用户态许可、initrd 和控制台；不修改或重新编译工具链、内核。

[2d896d7 完整 guest CI](https://github.com/passchaos/zev/actions/runs/50979648629) 的 ReleaseSafe/ReleaseFast 两个任务均成功。每种优化等级的四个配置各 16,416 输入，共 131,328 组；有 V 时实际许可为 yes、VLENB 为 16/32/64 字节，真正调用 RVV 并核对入口计数；无 V 时只走基线。保护页和 exec/off/on 转换也通过。原始公开报告、运行身份与固定内核摘要见 [ci.json](rvv_guest/ci.json)。

`tests/rvv/guest.zig` 作为 PID 1 挂载 proc，通过真实 HWPROBE 与 PR_RISCV_V_GET_CONTROL 确认 ISA/当前许可，再进入独立编译的 RVV 对象。基线主程序不包含 RVV 原语；专用入口通过普通切片展开的标量 ABI 调用，观测计数由基线回调保存。当前只验证普通 ABI 的原语对象，不提供生成 runtime Plan 的证书。

输入差分覆盖 16 个偏移与长度 0..1025，共 16,416 组；保护页尾部覆盖 0..2×VL 和指向禁止访问页的空切片。VLENB 只在许可成立后由专用对象读取；统计推进量来自每轮实际 VSETVLI。实际入口计数在一轮调用前后核对，不把源码选档当成执行证据。

许可转换由测试进程显式操作，库不调用 SET_CONTROL：确认 current ON 无法关闭，设置 next-exec OFF/inherit 不改变当前 ON，然后 fork/exec 自身使子进程真正 OFF。子进程确认 ELF V 位被屏蔽而 HWPROBE 仍报告 V，禁止状态只走标量；显式重新启用后，旧 ELF 位仍为零，独立当前许可恢复 yes，并实际调用 RVV。最后父进程恢复 next-exec 设置并核对子进程退出状态。

`prepare_rvv_initramfs.py` 构建固定 newc/gzip 镜像，直接编码控制台字符设备，无需在宿主创建设备或获得 root。独立 bsdtar 列出节点并核对实际 ELF 完全一致，重复生成的字节相同。ReleaseSafe 的 guest/对象编译与审计为 10/10 步，ReleaseFast 为 8/8 步；本机没有 qemu-system-riscv64，实际 boot 与执行由 Linux CI 完成。

CI 在 QEMU virt 的 VLEN 128/256/512 和无 V 四个配置中运行同一个基线 guest；无 V 环境只执行标量。每个配置要求实际状态、VLENB、全部结果、保护页与 exec/off/on 转换报告。QEMU 系统关闭只作用于该 VM；不共享宿主目录、不开放网络。报告与完整控制台输出归档；模拟器结果不作为硬件吞吐。

最终 RISC-V 产物 ISA 隔离和通用 ThreadHost/runtime Profile 仍需后续接入，本批原语对象审计不能替代这些证据。完整目标保持 active。

后续已接入 `riscv_v` 的真实 ThreadHost、具名生成 Plan 和最终 RISC-V ISA 审计，guest 使用 countStarts/vectorBytes 方法而不手工选择入口。0648229 的两个优化等级编译/最终 ISA 和新的生成式 full guest 131,328 输入均通过，见 [rvv_runtime.md](rvv_runtime.md)。前一版成功报告只覆盖当时的普通 ABI 入口；新 Plan 的八份实际报告独立保存在 [rvv_runtime/ci.json](rvv_runtime/ci.json)。

[34677b7 初次 CI](https://github.com/passchaos/zev/actions/runs/50978533535) 的两个 guest 任务未到 boot：`qemu-system-riscv64` 不存在。Ubuntu 当前把 RISC-V 系统模拟器放在独立 `qemu-system-riscv` 包，原安装的 `qemu-system-misc` 不含它。工作流修正包名并在启动前报告版本，脚本也检查 runner 是否存在；旧失败保留，修正后的两个任务已通过。官方包归属见 [Ubuntu QEMU RISC-V](https://www.ubuntu.com/hardware/docs/boards/how-to/ubuntu_supported/qemu-riscv/)。
