# Linux x86 guest CPU 上下线验证

独立 x86 Linux guest 使用 Alpine 3.23.3 的 `6.18.7-0-virt` 内核和两个 vCPU。内核、配置与 ISO 均校验固定 SHA-256。配置启用 SMP、CPU hotplug、procfs、sysfs 和 initramfs。测试程序以 guest PID 1 启动，将自己绑定在 CPU 0，通过 Linux `/sys/devices/system/cpu/cpu1/online` 下线和恢复 CPU 1，并在每步核对内核公布的 `online` 集合。普通进程调用该程序会被拒绝。

I/O 回调只决定何时执行内核操作。Zev 始终打开并读取真实 sysfs 与 procfs 文件。每次启动依次验证五个稳定快照和四个探测中的变化，覆盖以下路径。

- 在 `/proc/cpuinfo` 读取前分别下线和恢复 CPU 1。记录集合与初始在线范围不符时，必须报告 `cpuinfo/incomplete_data`。
- 在最后一次 `online` 读取前分别下线和恢复 CPU 1。最终集合改变时，必须报告 `online_after/scope_changed`。
- 每个过渡快照仅保留编译基线。普通 Plan 只执行一次基线入口，强制 `x86_v2` 被拒绝。稳定后重新探测并解析 process、thread 两种 Plan，核对标量结果、选择路径与实际入口计数。
- 用 `max` 和 `max,-sse4.2` 两个 CPU 配置启动同一份程序。前者在稳定状态必须有 `x86_v2`，后者必须因缺失 ISA 回退并拒绝强选。每次启动完成两个下线/上线循环，结束时恢复 `0-1`。

`ReleaseSafe` 和 `ReleaseFast` 的本机交叉构建及最终 ISA 各通过 40/40 步，覆盖 guest 与独立的亲和性测试程序。每个 initramfs 构建两次，字节完全一致。`bsdtar` 取出的 `/init` 与实际审计的 ELF 一致。默认 RISC-V 打包结果和 JSON 摘要与扩展前逐字节一致。[构建记录](x86_hotplug_guest/validation.json) · [ReleaseSafe ISA](x86_hotplug_guest/ReleaseSafe_isa.json) · [ReleaseFast ISA](x86_hotplug_guest/ReleaseFast_isa.json)

本机用 QEMU 11.2.0 启动两个优化等级各两次，四次均通过。每次有十次稳定快照入口调用和四次过渡期基线调用，共 56 次实际入口调用。两个 CPU 配置分别作用于整台 guest。同一执行域内的异构 ISA 和物理 CPU 热插拔仍待验证。CI 单独运行两个优化等级并归档串口输出。[ReleaseSafe 执行](x86_hotplug_guest/ReleaseSafe.json) · [ReleaseFast 执行](x86_hotplug_guest/ReleaseFast.json)

```sh
zig build x86-hotplug-guest-artifact test-x86-hotplug-guest-audit \
  -Dtarget=x86_64-linux-musl -Dcpu=baseline -Doptimize=ReleaseSafe -j1
python3 tools/prepare_rvv_initramfs.py --arch x86_64 \
  --artifact zig-out/bin/zev-x86-hotplug-guest --output zig-out/x86-hotplug/initramfs.gz
python3 tools/check_x86_hotplug_guest.py \
  --artifact zig-out/bin/zev-x86-hotplug-guest --initramfs zig-out/x86-hotplug/initramfs.gz \
  --output zig-out/x86-hotplug/execution.json
```
