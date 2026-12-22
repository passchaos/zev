# Linux x86 Debug 的严格基线 direct 消费

原版 Zig 0.16.0 编译的 Linux musl C 入口消费程序，最终 ELF 单独审计已符合严格基线。旧的完整检查在自托管基线身份对象的 `0x4044` 拒绝。该地址位于带函数大小的 `divideByZero` 之后和下一函数之前。原对象在调用 panic 转发函数后依赖其不返回，机器码缺少显式终止证据。

生成对象的 panic 转发现在在调用外部回调后放置硬件陷阱。x86 审计从实际 `rel32` 重定位解出目标。只有唯一的本地函数、精确入口偏移、连续直线指令和尾部 `UD2` 都能证实时，才按 ELF 符号大小划定调用者范围。可解析的跳转重定位若指向被排除的字节，审计拒绝。回归覆盖外部定义、重名、跳转绕过陷阱、错误偏移和进入尾部的重定位。默认 Zig 启动的 Debug 对照在 `mem.Alignment.fromByteUnits` 中仍因实际 `TZCNT` 被拒绝。

Alpine Linux 6.18.7-0-virt 在 QEMU `qemu64` 上启动。initramfs 中的消费 ELF 与完整审计报告 SHA-256 一致。程序报告 CPUID 无 BMI，完成 8,320 组切片差分、16,640 次观测入口和 193 个单 lane 输入。正常运行退出 0，独立 panic 测试发出消息后退出 70。QEMU 只作为行为证据。[摘要](linux_debug_direct/summary.json) · [完整启动和审计报告](linux_debug_direct/execution.json.gz)

跨目标回归覆盖 Linux x86 ReleaseSafe 的基线与运行时专用对象、AArch64 和 RVV 最终 ISA，以及无 BMI FreeBSD 客体的 Debug 与 ReleaseSafe 两档实际运行。原版 Zig 和最终 BMI 指令要求贯穿这些检查。

## 复现

```sh
zig build direct-c-consumer-artifact direct-c-consumer-audit \
  -Dtarget=x86_64-linux-musl -Dcpu=baseline -Doptimize=Debug \
  -Daudit-python=/path/to/audit-venv/bin/python -j1
qemu-x86_64 -cpu qemu64 zig-out/bin/zev-direct-consumer
qemu-x86_64 -cpu qemu64 zig-out/bin/zev-direct-consumer panic-check
```

Linux CI 在 QEMU 用户态运行这两条路径。本机系统客体的执行报告保留 Alpine 内核摘要、QEMU 参数和 init 源码。
