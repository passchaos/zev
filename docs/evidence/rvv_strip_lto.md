# RISC-V 裁剪产物与消费者 LTO

原版 Zig 0.16.0 编译基线 RISC-V Linux musl 程序。ReleaseSafe、ReleaseFast 各有一份未裁剪对照和三份 LLVM strip 产物。三份裁剪产物分别使用无 LTO、Full LTO、Thin LTO。LTO 只用于消费程序。最终审计报告中的基线身份和 RVV 内核对象摘要在每个优化等级下完全相同。

LLVM strip 会移动未映射的 `.riscv.attributes` 文件位置。初次审计在第一个程序头映射的偏移 `0x190` 处拒绝了 Full LTO 产物。该处是 `PT_RISCV_ATTRIBUTES.p_offset`，两个文件的属性段字节一致。审计现在要求属性段匹配唯一一份未分配的 RISC-V attribute section，位于所有加载段之外，并且只有文件偏移可以变化。属性内容、段大小、权限、地址和其余加载字节继续逐一比较。单元测试验证合法移位以及内容、权限、虚拟地址和架构变化的拒绝路径。[RISC-V ELF psABI](https://github.com/riscv-non-isa/riscv-elf-psabi-doc/blob/master/riscv-elf.adoc#program-header)

## 实际执行

本机使用 QEMU 11.2.0 和摘要固定的 Alpine Linux 6.18.7，在 VLEN 128/256/512 及无 V 的四种配置下启动八份 ELF，共执行 525,312 组差分输入。其中六份裁剪产物执行 393,984 组。每份产物均验证保护页、有 V 时的 OFF/ON 转换、无 V 时的基线回退，以及 fork 后旧线程 Plan 的拒绝。另在有 V 和无 V 下运行两个优化等级的实际探测迁移。

本机以发布门禁的同一校验器读取全部 ELF、符号文件、initramfs 与执行报告，从 initramfs 提取 `/init` 核对摘要，再核对实际执行的 Plan 和最终 ISA 报告。CI 在原有两项 RVV guest 配置内执行同样的校验。模拟器结果验证指令与行为。硬件吞吐仍待测。[本机摘要](rvv_strip_lto/summary.json) · [原始报告](rvv_strip_lto/reports.json.gz)

## 复现

```sh
zig build rvv-guest-stripped-artifact -Doptimize=ReleaseSafe -Drvv-guest-lto=full \
  -Daudit-python=/path/to/audit-venv/bin/python -Daudit-objdump=/path/to/llvm-objdump \
  -Drvv-guest-strip=/path/to/llvm-strip -j1
python3 tools/prepare_rvv_kernel.py --output zig-out/rvv-guest/kernel
python3 tools/prepare_rvv_initramfs.py --artifact zig-out/bin/zev-rvv-guest-full-stripped \
  --output zig-out/rvv-guest/full/initramfs.gz
python3 tools/check_rvv_guest.py --kernel-directory zig-out/rvv-guest/kernel \
  --initramfs zig-out/rvv-guest/full/initramfs.gz --output zig-out/rvv-guest/full/execution.json
```

使用 `none` 或 `thin` 时，产物名与报告目录随 LTO 选项变化。Full、Thin 的符号文件随 `rvv-guest/symbols/` 一起归档，无 LTO 的符号文件为同次链接的未裁剪基准。
