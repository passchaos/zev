# Linux x86 guest CPU 上下线验证

独立 x86 Linux guest 使用 Alpine 3.23.3 的 `6.18.7-0-virt` 内核和两个 vCPU。内核、配置与 ISO 均校验固定 SHA-256。配置启用 SMP、CPU hotplug、procfs、sysfs 和 initramfs。测试程序以 guest PID 1 启动，将自己绑定在 CPU 0，通过 Linux `/sys/devices/system/cpu/cpu1/online` 下线和恢复 CPU 1，并在每步核对内核公布的 `online` 集合。普通进程调用该程序会被拒绝。

I/O 回调只决定何时执行内核操作。Zev 始终打开并读取真实 sysfs 与 procfs 文件。每次启动依次验证五个稳定快照和四个探测中的变化，覆盖以下路径。

- 在 `/proc/cpuinfo` 读取前分别下线和恢复 CPU 1。记录集合与初始在线范围不符时，必须报告 `cpuinfo/incomplete_data`。
- 在最后一次 `online` 读取前分别下线和恢复 CPU 1。最终集合改变时，必须报告 `online_after/scope_changed`。
- 每个过渡快照仅保留编译基线。普通 Plan 只执行一次基线入口，强制 `x86_v2` 被拒绝。稳定后重新探测并解析 process、thread 两种 Plan，核对标量结果、选择路径与实际入口计数。
- 用 `max` 和 `max,-sse4.2` 两个 CPU 配置启动同一份程序。前者在稳定状态必须有 `x86_v2`，后者必须因缺失 ISA 回退并拒绝强选。每次启动完成两个下线/上线循环，结束时恢复 `0-1`。

`ReleaseSafe` 和 `ReleaseFast` 的本机交叉构建及最终 ISA 各通过 40/40 步，覆盖 guest 与独立的亲和性测试程序。每个 initramfs 构建两次，字节完全一致。`bsdtar` 取出的 `/init` 与实际审计的 ELF 一致。默认 RISC-V 打包结果和 JSON 摘要与扩展前逐字节一致。[构建记录](x86_hotplug_guest/validation.json) · [ReleaseSafe ISA](x86_hotplug_guest/ReleaseSafe_isa.json) · [ReleaseFast ISA](x86_hotplug_guest/ReleaseFast_isa.json)

本机首轮用 QEMU 11.2.0 启动两个优化等级各两次，四次均通过。每次有十次稳定快照入口调用和四次过渡期基线调用，共 56 次实际入口调用。[ReleaseSafe 执行](x86_hotplug_guest/ReleaseSafe.json) · [ReleaseFast 执行](x86_hotplug_guest/ReleaseFast.json)

## 同一 guest 的异构能力

第三种启动配置由 `max` 作为 CPU 0，CPU 1 使用同一模型并单独关闭 SSE4.2。测试实测两颗在线 CPU 上的 `CPUID.1:ECX[20]`，同时用 `getcpu()` 确认绑定位置。两颗 CPU 在线时，从任一 vCPU 探测并重新生成 process/thread Plan 都只能执行基线，强制 `x86_v2` 被拒绝。下线 CPU 1 后重新探测，CPU 0 的能力可覆盖整个在线集合，两个新 Plan 都命中 `x86_v2`。恢复 CPU 1 并重新确认两颗 CPU 的 CPUID 后，新 Plan 又回到基线。调用方按契约从变化点起替换已有 Plan。

加入异构用例后，`ReleaseSafe` 和 `ReleaseFast` 的 guest 与最终 ISA 检查各 27/27 步通过。三个配置在每个优化等级各完整启动一次，共 72 次实际入口调用，其中两个异构启动各有六次基线和两次 `x86_v2` 调用。所有执行报告关联实际被审计的 guest ELF；CI 复用同一套用例。当前证据覆盖 QEMU 里的 Linux CPU 上下线与不同 vCPU ISA。[执行与审计记录](x86_hotplug_guest/mixed_validation.json) · [ReleaseSafe](x86_hotplug_guest/mixed_ReleaseSafe.json) · [ReleaseFast](x86_hotplug_guest/mixed_ReleaseFast.json)

远端 `dedd05c` 与 `b91344f` 的两档 x86 guest 任务均通过最终 ISA 审计、完整 Linux 启动、CPU 上下线与证据归档。`b91344f` 每档的三个配置对应同一个实际 ELF SHA-256；异构结果同时保留 process 和 thread 的构建 ID。[CI 步骤与公开执行摘要](x86_hotplug_guest/ci.json)

```sh
zig build x86-hotplug-guest-artifact test-x86-hotplug-guest-audit \
  -Dtarget=x86_64-linux-musl -Dcpu=baseline -Doptimize=ReleaseSafe -j1
python3 tools/prepare_rvv_initramfs.py --arch x86_64 \
  --artifact zig-out/bin/zev-x86-hotplug-guest --output zig-out/x86-hotplug/initramfs.gz
python3 tools/check_x86_hotplug_guest.py \
  --artifact zig-out/bin/zev-x86-hotplug-guest --initramfs zig-out/x86-hotplug/initramfs.gz \
  --output zig-out/x86-hotplug/execution.json
```
