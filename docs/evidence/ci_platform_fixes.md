# Windows 参数与 ELF 符号伴随审计修正

公开 [CI run 50874451030](https://github.com/passchaos/zev/actions/runs/50874451030) 对应 `36f57d7`。观察时总状态仍为 queued，三项平台任务已有两项结束；不能据此声称全部平台通过。原始公开错误保留在 [ci_platform_annotations.json](ci_platform_annotations.json)。

Windows 已通过静态库步骤，但 release-tag smoke 报 `no step named '.1.0'`。实际命令显示 `-Drelease-tag=v0 .1.0`，错误发生在 shell 参数传递，尚未执行 tag 检查程序。工作流现在给包含小数点的 `-Drelease-tag=v0.1.0` 加引号；signed-tag smoke 同样显式引用参数。Windows 修正后的实际执行仍待新流水线确认。

Linux 已执行裁剪后的静态消费程序，随后符号伴随审计报 `runtime layout mismatch`。ELF 解析器保存的文件类型 `e_type` 被遍历节表时的 `sh_type` 覆盖，最终身份错误地包含最后一节的类型。裁剪工具删除调试/符号节会改变最后一节，从而拒绝运行布局一致的程序。修正使用独立 `elf_kind` 保存文件类型，运行段、地址、权限、实际字节和所有 SHF_ALLOC 节仍逐项核对。

新增回归覆盖非分配节的重新排序，以及真正改变 ELF 文件类型必须拒绝。原有代码、数据、执行段填充、入口、地址和 Mach-O 导出变更负例继续保留。

本机验证：符号伴随 19 项测试和性能统计 8 项测试通过，quoted release-tag 与 signed-tag diagnose 检查通过。x86-64 Linux musl 消费程序交叉链接成功；本机没有可用的 ELF strip 工具，原版 Zig 0.16 的 objcopy 对这次 `--strip-all` 报 `unimplemented`，因此本次未完成实际 ELF 裁剪审计。该失败不计为 Linux 执行或审计通过。修正后的远端平台结果继续单独记录。
